#!/usr/bin/env perl
# Unit tests for mailman3-lib.pl, using a fake Mailman REST server on a
# random local port. Needs a Webmin source tree for its core functions: set
# WEBMIN_ROOT, or have Webmin installed in /usr/share/webmin or
# /usr/libexec/webmin.
use strict;
use warnings;
use Test::More;
use IO::Socket::IP;
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use MIME::Base64 ();

my ($webmin) = grep { $_ && -r "$_/web-lib-funcs.pl" }
	($ENV{'WEBMIN_ROOT'}, "/usr/share/webmin", "/usr/libexec/webmin");
plan(skip_all => "Webmin core not found, set WEBMIN_ROOT") if (!$webmin);

our (%config, %gconfig);
require "$webmin/web-lib-funcs.pl";
require "$FindBin::Bin/../mailman3-lib.pl";

my $tmp = tempdir(CLEANUP => 1);

# Start a fake REST server that records requests and answers from a table
my $srv = IO::Socket::IP->new(LocalHost => "127.0.0.1", LocalPort => 0,
			      Listen => 10, ReuseAddr => 1) || die "listen: $@";
my $port = $srv->sockport();
my $log = "$tmp/requests.log";
my $pid = fork();
die "fork: $!" if (!defined($pid));
if (!$pid) {
	while(my $c = $srv->accept()) {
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
		open(my $lf, ">>", $log);
		print $lf JSON::PP->new->canonical->encode(
			{ method => $method, path => $path,
			  auth => $auth, body => $body,
			  proxyish => ($req =~ /^\S+ http:/ ? 1 : 0) }),"\n";
		close($lf);
		my ($code, $out) = &respond($method, $path, $auth, $body);
		print $c "HTTP/1.1 $code X\r\nContent-Type: application/json\r\n".
			 "Content-Length: ".length($out)."\r\n\r\n$out";
		close($c);
		}
	exit(0);
	}
END { kill('TERM', $pid) if ($pid); }

sub respond
{
my ($method, $path, $auth, $body) = @_;
my $good = MIME::Base64::encode("restadmin:s3cret", "");
return (401, '{"title": "401 Unauthorized"}') if (($auth || "") ne $good);
if ($path eq "/3.1/system/versions") {
	return (200, '{"mailman_version": "GNU Mailman 3.3.10 (Tom Sawyer)", '.
		     '"python_version": "3.13.5", "api_version": "3.1"}');
	}
if ($path =~ /^\/3\.1\/lists\?count=2&page=(\d+)$/) {
	my $p = $1;
	my @all = map { { list_id => "l$_.example.com" } } (1..5);
	my @e = grep { defined } @all[($p-1)*2 .. $p*2-1];
	return (200, encode_json({ entries => \@e, total_size => 5,
				   start => ($p-1)*2 }));
	}
if ($path eq "/3.1/domains?count=200&page=1") {
	return (200, '{"entries": [{"mail_host": "example.com"}], '.
		     '"total_size": 1, "start": 0}');
	}
if ($path eq "/3.1/domains/example.com/lists?count=200&page=1") {
	return (200, '{"total_size": 0, "start": 0}');
	}
if ($path eq "/3.1/lists/missing.example.com") {
	return (404, '{"title": "404 Not Found", "description": "No such list"}');
	}
if ($method eq "PATCH" && $path eq "/3.1/lists/l1.example.com/config") {
	return (204, "");
	}
if ($path eq "/3.1/badjson") {
	return (200, "not json");
	}
return (404, '{"title": "404 Not Found"}');
}

sub last_request
{
open(my $fh, "<", $log) || return { };
my @l = <$fh>;
close($fh);
return decode_json($l[-1]);
}

sub write_cfg
{
my ($text) = @_;
my $f = "$tmp/mailman.cfg";
open(my $fh, ">", $f) || die;
print $fh $text;
close($fh);
$config{'mailman_cfg'} = $f;
}

my $good_cfg = <<EOF;
# Comment
[mailman]
site_owner: owner\@example.com
layout: debian

[webservice]
hostname: localhost
port: $port
use_https: no
admin_user: restadmin
admin_pass: s3cret
api_version: 3.1
EOF

# --- INI parsing and credentials
&write_cfg($good_cfg);
my ($c, $err) = &mm3_rest_creds();
is($err, undef, "creds parse without error");
is($c->{'port'}, $port, "port read");
is($c->{'pass'}, "s3cret", "password read");
is($c->{'host'}, "localhost", "host read");

&write_cfg("[webservice]\nhostname: 0.0.0.0\nport: 8001\n");
($c, $err) = &mm3_rest_creds();
ok(!$c && $err =~ /only a local address/, "non-loopback REST host refused");

&write_cfg("[webservice]\nhostname: localhost\nuse_https: yes\n");
($c, $err) = &mm3_rest_creds();
ok(!$c && $err =~ /HTTPS/, "https refused");

&write_cfg("[webservice]\nport: 99999\n");
($c, $err) = &mm3_rest_creds();
ok(!$c && $err =~ /Invalid REST API port/, "bad port refused");

&write_cfg("[mailman]\nsite_owner: a\@b.c\n");
($c, $err) = &mm3_rest_creds();
is($c->{'port'}, 8001, "default port when section missing");
is($c->{'user'}, "restadmin", "default user when section missing");

$config{'mailman_cfg'} = "$tmp/does-not-exist.cfg";
($c, $err) = &mm3_rest_creds();
ok(!$c && $err =~ /Failed to open/, "missing config file reported");

# --- Requests
&write_cfg($good_cfg);
my ($v, $verr) = &mm3_versions();
is($verr, undef, "versions call ok");
like($v->{'mailman_version'}, qr/3\.3\.10/, "version decoded");
my $r = &last_request();
is($r->{'method'}, "GET", "GET used");
is($r->{'path'}, "/3.1/system/versions", "path includes api version");
is($r->{'proxyish'}, 0, "request is not in proxy form");

my ($lists, $lerr) = &mm3_rest_all("/lists", undef, 2);
is($lerr, undef, "paged fetch ok");
is(scalar(@$lists), 5, "all pages fetched");
is($lists->[4]->{'list_id'}, "l5.example.com", "last entry present");

my ($doms) = &mm3_list_domains();
is($doms->[0]->{'mail_host'}, "example.com", "domains listed");
my ($dl, $dlerr) = &mm3_list_lists("example.com");
is($dlerr, undef, "domain lists ok");
is(scalar(@$dl), 0, "empty collection without entries key");
($dl, $dlerr) = &mm3_list_lists("bad domain/../x");
ok($dlerr, "invalid domain refused before any request");

my ($d, $e, $st) = &mm3_rest("GET", "/lists/missing.example.com");
is($st, 404, "404 status returned");
like($e, qr/No such list/, "error description used");

($d, $e, $st) = &mm3_rest("PATCH", "/lists/l1.example.com/config",
			  { "max_message_size" => 100 });
is($e, undef, "PATCH ok");
is($st, 204, "204 status");
$r = &last_request();
is($r->{'method'}, "PATCH", "PATCH method sent");
is_deeply(decode_json($r->{'body'}), { max_message_size => 100 },
	  "JSON body sent");

($d, $e) = &mm3_rest("GET", "/badjson");
like($e, qr/invalid JSON/, "bad JSON reported");

($d, $e) = &mm3_rest("GET", "/lists?x=1");
like($e, qr/Invalid REST API path/, "query in path refused");
($d, $e) = &mm3_rest("GET", "/lists/a b");
like($e, qr/Invalid REST API path/, "space in path refused");
($d, $e) = &mm3_rest("GET \r\nX: y", "/lists");
like($e, qr/Invalid HTTP method/, "header injection via method refused");

is(&mm3_url_escape("a b/c&d"), "a%20b%2Fc%26d", "escaping");

# Wrong password
&write_cfg($good_cfg =~ s/s3cret/wrong/r);
($d, $e, $st) = &mm3_rest("GET", "/system/versions");
is($st, 401, "401 status");
like($e, qr/rejected the admin_user/, "auth error explained");

# Nothing listening
my $dead = IO::Socket::IP->new(LocalHost => "127.0.0.1", LocalPort => 0,
			       Listen => 1);
my $deadport = $dead->sockport();
close($dead);
&write_cfg("[webservice]\nport: $deadport\n");
($d, $e) = &mm3_rest("GET", "/system/versions");
like($e, qr/Failed to connect/, "connection failure reported");

# Response parser edge cases
($d, $e) = &mm3_parse_response("garbage");
like($e, qr/Invalid response/, "garbage response rejected");
($d, $e, $st) = &mm3_parse_response("HTTP/1.0 500 Oops\r\n\r\nboom");
is($st, 500, "500 status");
like($e, qr/error 500 : boom/, "plain-text error body included");

done_testing();
