# A tiny fake Mailman Core REST server for unit tests. It runs in a forked
# child on a random local port, keeps state in a JSON file so the parent can
# inspect it, and logs every request.
package FakeMailman;
use strict;
use warnings;
use IO::Socket::IP;
use JSON::PP;
use MIME::Base64 ();
use File::Temp qw(tempdir);

sub new
{
my ($class, %opts) = @_;
my $self = bless { dir => tempdir(CLEANUP => 1),
		   user => $opts{user} || "restadmin",
		   pass => $opts{pass} || "s3cret",
		   handler => $opts{handler} }, $class;
$self->save_state($opts{state} || { domains => {}, lists => {},
				    members => [], fail => {} });
my $srv = IO::Socket::IP->new(LocalHost => "127.0.0.1", LocalPort => 0,
			      Listen => 10, ReuseAddr => 1) || die "listen: $@";
$self->{port} = $srv->sockport();
my $pid = fork();
die "fork: $!" if (!defined($pid));
if (!$pid) {
	while(my $c = $srv->accept()) {
		$self->serve($c);
		close($c);
		}
	exit(0);
	}
close($srv);
$self->{pid} = $pid;
return $self;
}

sub DESTROY
{
my ($self) = @_;
if ($self->{pid}) {
	kill('TERM', $self->{pid});
	waitpid($self->{pid}, 0);
	}
}

sub port { $_[0]->{port} }

sub state_file { $_[0]->{dir}."/state.json" }
sub log_file { $_[0]->{dir}."/requests.log" }

sub load_state
{
my ($self) = @_;
open(my $fh, "<", $self->state_file) || die;
local $/;
my $j = <$fh>;
close($fh);
return decode_json($j);
}

sub save_state
{
my ($self, $st) = @_;
open(my $fh, ">", $self->state_file) || die;
print $fh JSON::PP->new->canonical->encode($st);
close($fh);
}

sub requests
{
my ($self) = @_;
open(my $fh, "<", $self->log_file) || return ();
my @r = map { decode_json($_) } <$fh>;
close($fh);
return @r;
}

sub clear_requests { unlink($_[0]->log_file) }

sub serve
{
my ($self, $c) = @_;
my $req = "";
while(my $l = <$c>) {
	$req .= $l;
	last if ($l =~ /^\r?\n$/);
	}
my ($len) = $req =~ /Content-Length:\s*(\d+)/i;
my $body = "";
read($c, $body, $len) if ($len);
my ($method, $path) = $req =~ /^(\S+)\s+(\S+)/;
my ($auth) = $req =~ /Authorization:\s*Basic\s+(\S+)/i;
open(my $lf, ">>", $self->log_file);
print $lf JSON::PP->new->canonical->encode(
	{ method => $method, path => $path, body => $body,
	  proxyish => ($req =~ /^\S+ http:/ ? 1 : 0) }),"\n";
close($lf);
my ($code, $out);
if (($auth || "") ne MIME::Base64::encode("$self->{user}:$self->{pass}", "")) {
	($code, $out) = (401, '{"title": "401 Unauthorized"}');
	}
elsif ($self->{handler}) {
	($code, $out) = $self->{handler}->($method, $path, $body);
	}
($code, $out) = $self->default_handler($method, $path, $body)
	if (!$code);
$out = "" if (!defined($out));
print $c "HTTP/1.1 $code X\r\nContent-Type: application/json\r\n".
	 "Content-Length: ".length($out)."\r\n\r\n$out";
}

# A stateful subset of Mailman's REST API: domains, lists, config, members
sub default_handler
{
my ($self, $method, $path, $body) = @_;
my $st = $self->load_state();
my $in = $body ne "" ? decode_json($body) : {};
my $key = "$method $path";
$key =~ s/\?.*$//;
if (my $f = $st->{fail}->{$key}) {
	return ($f->[0], encode_json({ title => "fail", description => $f->[1] }));
	}
my @nf = (404, '{"title": "404 Not Found"}');
my @r;
if ($path =~ m{^/3\.1/system/versions$}) {
	@r = (200, '{"mailman_version": "GNU Mailman 3.3.10", "api_version": "3.1", "python_version": "3.13"}');
	}
elsif ($method eq "GET" && $path =~ m{^/3\.1/domains/([^/?]+)$}) {
	@r = $st->{domains}->{$1} ? (200, encode_json({ mail_host => $1 })) : @nf;
	}
elsif ($method eq "POST" && $path eq "/3.1/domains") {
	if ($st->{domains}->{$in->{mail_host}}) {
		@r = (400, '{"title": "400", "description": "Duplicate email host"}');
		}
	else {
		$st->{domains}->{$in->{mail_host}} = 1;
		@r = (201, "");
		}
	}
elsif ($method eq "POST" && $path eq "/3.1/lists") {
	my ($n, $d) = split(/\@/, $in->{fqdn_listname});
	if (!$st->{domains}->{$d}) {
		@r = (400, '{"title": "400", "description": "Domain does not exist: '.$d.'"}');
		}
	elsif ($st->{lists}->{"$n.$d"}) {
		@r = (400, '{"title": "400", "description": "Mailing list exists"}');
		}
	else {
		$st->{lists}->{"$n.$d"} = { list_name => $n, mail_host => $d,
			fqdn_listname => "$n\@$d", list_id => "$n.$d",
			display_name => ucfirst($n), description => "",
			member_count => 0, config => {} };
		@r = (201, "");
		}
	}
elsif ($method eq "GET" && $path =~ m{^/3\.1/(?:domains/([^/]+)/)?lists\?}) {
	my $d = $1;
	my @e = map { my %l = %$_; delete($l{config}); \%l }
		grep { !$d || $_->{mail_host} eq $d }
		map { $st->{lists}->{$_} } sort keys %{$st->{lists}};
	@r = (200, encode_json({ start => 0, total_size => scalar(@e),
				 (@e ? (entries => \@e) : ()) }));
	}
elsif ($method eq "PATCH" && $path =~ m{^/3\.1/lists/([^/]+)/config$}) {
	my $l = $st->{lists}->{$1};
	if (!$l) { @r = @nf; }
	else {
		$l->{config}->{$_} = $in->{$_} foreach (keys %$in);
		$l->{description} = $in->{description} if (exists($in->{description}));
		@r = (204, "");
		}
	}
elsif ($method eq "DELETE" && $path =~ m{^/3\.1/lists/([^/]+)$}) {
	@r = delete($st->{lists}->{$1}) ? (204, "") : @nf;
	}
elsif ($method eq "POST" && $path eq "/3.1/members") {
	if (!$st->{lists}->{$in->{list_id}}) {
		@r = (400, '{"title": "400", "description": "No such list"}');
		}
	else {
		push(@{$st->{members}}, $in);
		@r = (201, "");
		}
	}
else {
	@r = @nf;
	}
$self->save_state($st);
return @r;
}

1;
