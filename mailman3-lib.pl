# Functions for talking to the Mailman 3 Core REST API, and for reporting
# the status of a Mailman 3 installation. Loaded by virtualmin-mailman-lib.pl.
#
# Every function that can fail returns ($result, $error), where $error is a
# plain-text message (not HTML) or undef on success.

use strict;
use warnings;
no warnings "once";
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

# mm3_valid_list_name(name)
# Returns 1 if a list local part is safe to use
sub mm3_valid_list_name
{
my ($n) = @_;
return defined($n) && $n =~ /^[a-z0-9][a-z0-9\.\-\_]{0,63}$/ &&
       $n !~ /\.\./ && $n !~ /\.$/ ? 1 : 0;
}

# mm3_valid_domain(domain)
# Returns 1 if a mail domain name is safe to use
sub mm3_valid_domain
{
my ($d) = @_;
return defined($d) && length($d) <= 253 &&
       $d =~ /^[a-z0-9]([a-z0-9\-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9\-]*[a-z0-9])?)+$/i
	? 1 : 0;
}

# mm3_list_id(name, domain)
# Returns the REST list ID for a list, like news.example.com
sub mm3_list_id
{
my ($name, $dom) = @_;
return lc($name).".".lc($dom);
}

# mm3_ensure_domain(domain)
# Creates a Mailman mail domain if it does not exist yet. Returns an error
# message or undef.
sub mm3_ensure_domain
{
my ($dom) = @_;
&mm3_valid_domain($dom) || return "Invalid domain name";
my ($d, $err, $st) = &mm3_rest("GET", "/domains/".&mm3_url_escape(lc($dom)));
return undef if (!$err);
return $err if ($st != 404);
($d, $err) = &mm3_rest("POST", "/domains", { 'mail_host' => lc($dom) });
return $err;
}

# mm3_create_list(name, domain, [description], [language], [owner-email])
# Creates a list through the REST API, creating its Mailman domain if needed,
# then sets the description, language and owner. If a later step fails the
# new list is removed again. Returns an error message or undef.
sub mm3_create_list
{
my ($name, $dom, $desc, $lang, $owner) = @_;
$name = lc($name);
&mm3_valid_list_name($name) || return "Invalid list name";
&mm3_valid_domain($dom) || return "Invalid domain name";
if (defined($lang) && $lang ne "") {
	$lang =~ /^[a-z]{2,3}(_[A-Za-z]{2,4})?$/ || return "Invalid language";
	}
if (defined($owner) && $owner ne "") {
	$owner =~ /^[^\s\@<>"',;]+\@[a-z0-9\.\-]+$/i ||
		return "Invalid owner email address";
	}
my $err = &mm3_ensure_domain($dom);
return $err if ($err);
my $fqdn = $name."\@".lc($dom);
(undef, $err) = &mm3_rest("POST", "/lists", { 'fqdn_listname' => $fqdn });
return $err if ($err);
my $id = &mm3_list_id($name, $dom);

# Settings and owner. Any failure removes the half-created list.
my %conf;
$conf{'description'} = $desc if (defined($desc) && $desc ne "");
$conf{'preferred_language'} = $lang if (defined($lang) && $lang ne "");
if (%conf) {
	(undef, $err) = &mm3_rest("PATCH", "/lists/".&mm3_url_escape($id).
					   "/config", \%conf);
	}
if (!$err && defined($owner) && $owner ne "") {
	(undef, $err) = &mm3_rest("POST", "/members",
				  { 'list_id' => $id,
				    'subscriber' => $owner,
				    'role' => 'owner' });
	}
if ($err) {
	&mm3_rest("DELETE", "/lists/".&mm3_url_escape($id));
	return $err;
	}
return undef;
}

# mm3_delete_list(name, domain)
# Deletes a list through the REST API. Returns an error message or undef.
sub mm3_delete_list
{
my ($name, $dom) = @_;
&mm3_valid_list_name(lc($name)) || return "Invalid list name";
&mm3_valid_domain($dom) || return "Invalid domain name";
my (undef, $err) = &mm3_rest("DELETE", "/lists/".
			     &mm3_url_escape(&mm3_list_id($name, $dom)));
return $err;
}

# mm3_postfix_merge_value(current-value, expanded-value, map)
# Given a Postfix parameter's value as written (or its default), and its value
# with $variables expanded, returns the new value with map appended, or undef
# if the map is already present. Never removes or reorders existing entries.
sub mm3_postfix_merge_value
{
my ($cur, $real, $map) = @_;
$cur = "" if (!defined($cur));
$real = $cur if (!defined($real));
foreach my $v ($cur, $real) {
	return undef if (&indexof($map, split(/[\s,]+/, $v)) >= 0);
	}
$cur =~ s/^\s+//;
$cur =~ s/[\s,]+$//;
return $cur eq "" ? $map : "$cur, $map";
}

# mm3_postfix_maps()
# Returns a list of [ parameter, map ] pairs that Mailman 3 needs in main.cf
sub mm3_postfix_maps
{
my $var = $config{'mailman_var'} || $config{'mailman_dir'} ||
	  "/var/lib/mailman3";
return ( [ "transport_maps", "hash:$var/data/postfix_lmtp" ],
	 [ "local_recipient_maps", "hash:$var/data/postfix_lmtp" ],
	 [ "relay_domains", "hash:$var/data/postfix_domains" ] );
}

# mm3_setup_postfix()
# Makes sure Postfix main.cf includes Mailman's maps, appending to existing
# values only. main.cf is backed up first, `postfix check` is run after the
# change, and the backup is restored if anything fails. Postfix is reloaded
# only after a successful check. Returns (number-of-changes, error).
sub mm3_setup_postfix
{
&foreign_check("postfix") || return (0, "The Postfix module is not installed");
&foreign_require("postfix");
my $maincf = $postfix::config{'postfix_config_file'};
-r $maincf || return (0, "Postfix config file $maincf was not found");

# Work out what needs to change
&postfix::lock_postfix_files();
my @changes;
foreach my $pm (&mm3_postfix_maps()) {
	my ($param, $map) = @$pm;
	my $cur = &postfix::get_current_value($param, 1);
	if (!defined($cur) || $cur eq "") {
		# Not in main.cf, so start from Postfix's built-in default
		$cur = &postfix::get_default_value($param);
		}
	my $real = &postfix::get_real_value($param);
	my $new = &mm3_postfix_merge_value($cur, $real, $map);
	push(@changes, [ $param, $new ]) if (defined($new));
	}
if (!@changes) {
	&postfix::unlock_postfix_files();
	return (0, undef);
	}

# Back up main.cf
my $bdir = &mm3_backup_dir()."/postfix";
my $derr = &mm3_make_private_dir($bdir);
if ($derr) {
	&postfix::unlock_postfix_files();
	return (0, $derr);
	}
my @tm = localtime(time());
my $backup = sprintf("%s/main.cf.%04d%02d%02d-%02d%02d%02d.%d", $bdir,
		     $tm[5]+1900, $tm[4]+1, $tm[3], $tm[2], $tm[1], $tm[0], $$);
my $cerr = &mm3_copy_file($maincf, $backup, 0600);
if ($cerr) {
	&postfix::unlock_postfix_files();
	return (0, "Failed to back up $maincf : $cerr");
	}

# Apply, check and roll back on failure
my $err;
{
	local $main::error_must_die = 1;
	eval {
		foreach my $c (@changes) {
			&postfix::set_current_value($c->[0], $c->[1], 1);
			}
		};
	}
if ($@) {
	$err = "Failed to update $maincf : ".&mm3_clean_die($@);
	}
else {
	my $cerr = &postfix::check_postfix();
	$err = "postfix check failed after the change : $cerr" if ($cerr);
	}
if ($err) {
	my $rerr = &mm3_copy_file($backup, $maincf);
	&unflush_file_lines($maincf);
	if ($rerr) {
		&postfix::unlock_postfix_files();
		return (0, "$err. Restoring $maincf from $backup also ".
			   "failed : $rerr");
		}
	&postfix::unlock_postfix_files();
	return (0, "$err. The original $maincf was restored from $backup");
	}
&postfix::unlock_postfix_files();
&webmin_log("postfix", undef, undef,
	    { 'changes' => join(" ", map { $_->[0] } @changes),
	      'backup' => $backup });
my $rerr = &postfix::reload_postfix();
return (scalar(@changes), $rerr ? "Postfix was updated but the reload ".
				   "failed : $rerr" : undef);
}

# mm3_backup_dir()
# Returns the directory for this module's own backups of changed files
sub mm3_backup_dir
{
our ($module_var_directory, $module_config_directory);
return ($module_var_directory || $module_config_directory)."/backups";
}

# mm3_make_private_dir(dir)
# Creates a directory and any missing parents with mode 0700. Returns an
# error message or undef.
sub mm3_make_private_dir
{
my ($dir) = @_;
my $path = "";
foreach my $p (grep { $_ ne "" } split(/\//, $dir)) {
	$path .= "/".$p;
	next if (-d $path);
	mkdir($path, 0700) || return "Failed to create $path : $!";
	}
chmod(0700, $dir);
return undef;
}

# mm3_copy_file(source, dest, [mode])
# Copies a file's contents. An existing destination is overwritten in place,
# keeping its owner and permissions; a new one gets the given mode. Returns an
# error message or undef.
sub mm3_copy_file
{
my ($src, $dst, $mode) = @_;
open(my $in, "<", $src) || return "$src : $!";
binmode($in);
my $existed = -e $dst;
open(my $out, ">", $dst) || do { close($in); return "$dst : $!" };
binmode($out);
chmod($mode, $dst) if (!$existed && defined($mode));
my $buf;
while(1) {
	my $got = read($in, $buf, 65536);
	if (!defined($got)) {
		close($in); close($out);
		return "$src : $!";
		}
	last if (!$got);
	if (!print $out $buf) {
		close($in); close($out);
		return "$dst : $!";
		}
	}
close($in);
close($out) || return "$dst : $!";
return undef;
}

# mm3_clean_die(message)
# Strips HTML and trailing newlines from an error caught from &error
sub mm3_clean_die
{
my ($m) = @_;
$m =~ s/<[^>]+>//g;
$m =~ s/\s+$//;
return $m;
}

1;
