# Functions for talking to the Mailman 3 Core REST API, and for reporting
# the status of a Mailman 3 installation. Loaded by virtualmin-mailman-lib.pl.
#
# Every function that can fail returns ($result, $error), where $error is a
# plain-text message (not HTML) or undef on success.

use strict;
use warnings;
use IO::Socket::IP;
our (%config, %text);

# Hostnames that the REST API may be reached on. Mailman's REST API is an
# administrative interface and must never be used over a non-local address.
our @mm3_loopback_hosts = ( "localhost", "127.0.0.1", "::1", "[::1]",
			    "ip6-localhost" );

# Defaults from Mailman Core's schema.cfg [webservice] section
our %mm3_webservice_defaults = ( 'hostname' => 'localhost',
				 'port' => 8001,
				 'use_https' => 'no',
				 'api_version' => '3.1',
				 'admin_user' => 'restadmin',
				 'admin_pass' => 'restpass' );

our $mm3_rest_timeout = 10;
our $mm3_max_response = 16*1024*1024;

# mm3_config_file()
# Returns the path to Mailman 3's main config file
sub mm3_config_file
{
return $config{'mailman_cfg'} || "/etc/mailman3/mailman.cfg";
}

# mm3_parse_ini(file)
# Parses a Mailman (lazr.config) style INI file into a hash ref of sections,
# each a hash ref of lower-cased keys. Returns (hashref, error).
sub mm3_parse_ini
{
my ($file) = @_;
my %rv;
open(my $fh, "<", $file) || return (undef, "Failed to open $file : $!");
my $sect = "";
my $lastkey;
while(my $l = <$fh>) {
	$l =~ s/\r?\n$//;
	if ($l =~ /^\s*[#;]/ || $l =~ /^\s*$/) {
		# Comment or blank line
		$lastkey = undef if ($l =~ /^\s*$/);
		next;
		}
	if ($l =~ /^\[([^\]]+)\]\s*$/) {
		$sect = lc($1);
		$rv{$sect} ||= { };
		$lastkey = undef;
		}
	elsif ($l =~ /^\s+(\S.*)$/ && $lastkey) {
		# Continuation of a multi-line value
		$rv{$sect}->{$lastkey} .= "\n".$1;
		}
	elsif ($l =~ /^([^:=\s][^:=]*?)\s*[:=]\s*(.*?)\s*$/) {
		$lastkey = lc($1);
		$rv{$sect}->{$lastkey} = $2;
		}
	}
close($fh);
return (\%rv, undef);
}

# mm3_rest_creds()
# Returns a hash ref with keys host, port, api_version, user and pass for the
# Mailman REST API, read from mailman.cfg, or (undef, error).
sub mm3_rest_creds
{
my $file = &mm3_config_file();
my ($ini, $err) = &mm3_parse_ini($file);
return (undef, $err) if ($err);
my %ws = ( %mm3_webservice_defaults, %{$ini->{'webservice'} || { }} );
my $host = lc($ws{'hostname'});
if (&indexof($host, @mm3_loopback_hosts) < 0) {
	return (undef, "The Mailman REST API in $file is set to listen on ".
		       "$ws{'hostname'}, but only a local address is supported");
	}
$host = "::1" if ($host eq "[::1]");
if ($ws{'port'} !~ /^\d+$/ || $ws{'port'} < 1 || $ws{'port'} > 65535) {
	return (undef, "Invalid REST API port $ws{'port'} in $file");
	}
if ($ws{'use_https'} =~ /^(yes|true|on|1)$/i) {
	return (undef, "HTTPS for the local Mailman REST API is not supported");
	}
if ($ws{'api_version'} !~ /^3\.[01]$/) {
	return (undef, "Unsupported REST API version $ws{'api_version'}");
	}
return ({ 'host' => $host,
	  'port' => $ws{'port'},
	  'api_version' => $ws{'api_version'},
	  'user' => $ws{'admin_user'},
	  'pass' => $ws{'admin_pass'} }, undef);
}

# mm3_url_escape(string)
# Escapes a string for use as one path segment or query value
sub mm3_url_escape
{
my ($s) = @_;
$s = "" if (!defined($s));
$s =~ s/([^A-Za-z0-9\-\_\.\~\@])/sprintf("%%%02X", ord($1))/ge;
return $s;
}

# mm3_rest(method, path, [&body], [&query], [&creds])
# Calls the Mailman REST API. path is relative to the API version, like
# "/lists". Returns (decoded JSON or {} for an empty body, error, http-status).
sub mm3_rest
{
my ($method, $path, $body, $query, $creds) = @_;
$method =~ /^(GET|POST|PATCH|PUT|DELETE)$/ ||
	return (undef, "Invalid HTTP method $method", 0);
$path =~ /^\/[A-Za-z0-9\-\_\.\~\@\%\/]*$/ ||
	return (undef, "Invalid REST API path", 0);
if (!$creds) {
	my $err;
	($creds, $err) = &mm3_rest_creds();
	return (undef, $err, 0) if ($err);
	}

# Build the request
my $page = "/".$creds->{'api_version'}.$path;
if ($query && %$query) {
	$page .= "?".join("&", map { &mm3_url_escape($_)."=".
				     &mm3_url_escape($query->{$_}) }
				   sort keys %$query);
	}
my $content = "";
if (defined($body)) {
	$content = &convert_to_json($body);
	}
my $auth = &encode_base64($creds->{'user'}.":".$creds->{'pass'}, 'noeol');
$auth =~ tr/\r\n//d;
my $hosthdr = $creds->{'host'} =~ /:/ ? "[$creds->{'host'}]"
				      : $creds->{'host'};
my $req = "$method $page HTTP/1.0\r\n".
	  "Host: $hosthdr:$creds->{'port'}\r\n".
	  "User-Agent: Webmin virtualmin-mailman\r\n".
	  "Accept: application/json\r\n".
	  "Authorization: Basic $auth\r\n";
if (defined($body)) {
	$req .= "Content-Type: application/json\r\n".
		"Content-Length: ".length($content)."\r\n";
	}
$req .= "Connection: close\r\n\r\n".$content;

# Connect directly, never through any configured HTTP proxy, as the
# request carries the REST admin password
my $sock = IO::Socket::IP->new(
	PeerHost => $creds->{'host'},
	PeerPort => $creds->{'port'},
	Proto => 'tcp',
	Timeout => $mm3_rest_timeout);
if (!$sock) {
	return (undef, "Failed to connect to the Mailman REST API on ".
		       "$creds->{'host'} port $creds->{'port'} : $@", 0);
	}
my $resp = "";
my $ok = eval {
	local $SIG{ALRM} = sub { die "timeout\n" };
	alarm($mm3_rest_timeout);
	print $sock $req;
	while(1) {
		my $buf;
		my $got = sysread($sock, $buf, 65536);
		die "read failed : $!\n" if (!defined($got));
		last if (!$got);
		$resp .= $buf;
		die "response too large\n"
			if (length($resp) > $mm3_max_response);
		}
	alarm(0);
	1;
	};
alarm(0);
close($sock);
if (!$ok) {
	my $e = $@;
	$e =~ s/\n$//;
	return (undef, "Mailman REST API request failed : $e", 0);
	}
return &mm3_parse_response($resp);
}

# mm3_parse_response(raw-http-response)
# Splits an HTTP response and decodes its JSON body. Returns the same values
# as mm3_rest.
sub mm3_parse_response
{
my ($resp) = @_;
my ($head, $rbody) = split(/\r?\n\r?\n/, $resp, 2);
$rbody = "" if (!defined($rbody));
$head ||= "";
$head =~ /^HTTP\/1\.\d\s+(\d{3})/ ||
	return (undef, "Invalid response from the Mailman REST API", 0);
my $status = $1;
my $data;
if ($rbody =~ /\S/) {
	$data = eval { &convert_from_json($rbody) };
	if ($@ && $status < 300) {
		return (undef, "Mailman REST API returned invalid JSON", $status);
		}
	}
if ($status == 401) {
	return (undef, "The Mailman REST API rejected the admin_user and ".
		       "admin_pass from ".&mm3_config_file(), $status);
	}
if ($status >= 400) {
	my $msg = ref($data) eq 'HASH' ? ($data->{'description'} ||
					  $data->{'title'}) : undef;
	if (!$msg && $rbody =~ /\S/ && length($rbody) < 1000) {
		($msg = $rbody) =~ s/\s+$//;
		}
	return (undef, "Mailman REST API error $status".
		       ($msg ? " : $msg" : ""), $status);
	}
return (ref($data) ? $data : { }, undef, $status);
}

# mm3_rest_all(path, [&query], [page-size])
# Fetches every entry of a paged REST collection. Returns (&entries, error).
sub mm3_rest_all
{
my ($path, $query, $size) = @_;
$size ||= 200;
my @rv;
my $creds;
my $err;
($creds, $err) = &mm3_rest_creds();
return (undef, $err) if ($err);
for(my $page=1; ; $page++) {
	my ($data, $e) = &mm3_rest("GET", $path,
		undef, { %{$query || { }}, 'count' => $size, 'page' => $page },
		$creds);
	return (undef, $e) if ($e);
	my $entries = $data->{'entries'} || [ ];
	push(@rv, @$entries);
	last if (@$entries < $size ||
		 !$data->{'total_size'} || @rv >= $data->{'total_size'});
	last if ($page > 10000);	# Safety limit
	}
return (\@rv, undef);
}

# mm3_versions()
# Returns a hash ref with mailman_version, python_version and api_version,
# or (undef, error)
sub mm3_versions
{
my ($data, $err) = &mm3_rest("GET", "/system/versions");
return (undef, $err) if ($err);
return ($data, undef);
}

# mm3_list_domains()
# Returns an array ref of Mailman domain hashes, or (undef, error)
sub mm3_list_domains
{
return &mm3_rest_all("/domains");
}

# mm3_list_lists([domain])
# Returns an array ref of Mailman list hashes, optionally only those in one
# mail domain, or (undef, error)
sub mm3_list_lists
{
my ($dom) = @_;
if ($dom) {
	$dom =~ /^[a-z0-9\.\-\_]+$/i || return (undef, "Invalid domain name");
	return &mm3_rest_all("/domains/".&mm3_url_escape($dom)."/lists");
	}
return &mm3_rest_all("/lists");
}

# mm3_service_status(unit)
# Returns 1 if a systemd unit is active, 0 if not, or -1 if unknown
sub mm3_service_status
{
my ($unit) = @_;
$unit =~ /^[a-z0-9\-\@\.]+$/ || return -1;
&has_command("systemctl") || return -1;
my $out = &backquote_command("systemctl is-active ".quotemeta($unit).
			     " 2>/dev/null </dev/null");
$out =~ s/\s+$//;
return $out eq "active" ? 1 : $out eq "" ? -1 : 0;
}

# mm3_postfix_status()
# Returns a hash ref describing whether Postfix is set up to deliver to
# Mailman over LMTP. Read only.
sub mm3_postfix_status
{
my %rv;
return \%rv if (!&foreign_check("postfix"));
&foreign_require("postfix");
my $var = $config{'mailman_var'} || $config{'mailman_dir'} ||
	  "/var/lib/mailman3";
my $lmtp = "hash:$var/data/postfix_lmtp";
my $doms = "hash:$var/data/postfix_domains";
my $has = sub {
	my ($param, $want) = @_;
	my $v = &postfix::get_real_value($param) || "";
	return &indexof($want, split(/[\s,]+/, $v)) >= 0 ? 1 : 0;
	};
$rv{'transport_maps'} = &$has("transport_maps", $lmtp);
$rv{'local_recipient_maps'} = &$has("local_recipient_maps", $lmtp);
$rv{'relay_domains'} = &$has("relay_domains", $doms);
$rv{'recipient_delimiter'} = &postfix::get_real_value("recipient_delimiter");
$rv{'lmtp_map_file'} = -r "$var/data/postfix_lmtp" ? 1 : 0;
return \%rv;
}

# mm3_status()
# Returns a hash ref describing the state of the Mailman 3 installation, for
# the status page. Never changes anything.
sub mm3_status
{
my %rv;
$rv{'config_file'} = &mm3_config_file();
$rv{'config_exists'} = -r $rv{'config_file'} ? 1 : 0;
foreach my $u ("mailman3", "mailman3-web", "postfix", "postgresql") {
	$rv{'service'}->{$u} = &mm3_service_status($u);
	}
my ($creds, $err) = &mm3_rest_creds();
if ($err) {
	$rv{'rest_error'} = $err;
	}
else {
	$rv{'rest_url'} = "http://".($creds->{'host'} =~ /:/ ?
		"[$creds->{'host'}]" : $creds->{'host'}).":$creds->{'port'}/".
		$creds->{'api_version'}."/";
	$rv{'rest_default_pass'} =
		$creds->{'pass'} eq $mm3_webservice_defaults{'admin_pass'};
	my ($ver, $verr) = &mm3_versions();
	if ($verr) {
		$rv{'rest_error'} = $verr;
		}
	else {
		$rv{'versions'} = $ver;
		my ($doms) = &mm3_list_domains();
		my ($lists) = &mm3_list_lists();
		$rv{'domain_count'} = $doms ? scalar(@$doms) : undef;
		$rv{'list_count'} = $lists ? scalar(@$lists) : undef;
		}
	}
$rv{'postfix'} = &mm3_postfix_status();
$rv{'web_cmd'} = &get_mailman_web_cmd() if (defined(&get_mailman_web_cmd));
$rv{'web_sock'} = $config{'mailman_web_sock'};
$rv{'web_sock_exists'} = $rv{'web_sock'} && -S $rv{'web_sock'} ? 1 : 0;
return \%rv;
}

1;
