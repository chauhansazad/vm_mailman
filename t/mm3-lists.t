#!/usr/bin/env perl
# Unit tests for Mailman 3 list create/delete/inventory in mailman3-lib.pl
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/lib";
use FakeMailman;

my ($webmin) = grep { $_ && -r "$_/web-lib-funcs.pl" }
	($ENV{'WEBMIN_ROOT'}, "/usr/share/webmin", "/usr/libexec/webmin");
plan(skip_all => "Webmin core not found, set WEBMIN_ROOT") if (!$webmin);

our (%config, %gconfig);
require "$webmin/web-lib-funcs.pl";
require "$FindBin::Bin/../mailman3-lib.pl";

my $fake = FakeMailman->new();
my $tmp = tempdir(CLEANUP => 1);
open(my $fh, ">", "$tmp/mailman.cfg") || die;
print $fh "[webservice]\nhostname: 127.0.0.1\nport: ".$fake->port.
	  "\nadmin_user: restadmin\nadmin_pass: s3cret\n";
close($fh);
$config{'mailman_cfg'} = "$tmp/mailman.cfg";

# --- Validation
ok(&mm3_valid_list_name("news"), "simple name ok");
ok(&mm3_valid_list_name("my.list-2_x"), "dots, dashes and underscores ok");
ok(!&mm3_valid_list_name("-bad"), "leading dash refused");
ok(!&mm3_valid_list_name("a b"), "space refused");
ok(!&mm3_valid_list_name("a..b"), "double dot refused");
ok(!&mm3_valid_list_name("x" x 65), "too long refused");
ok(!&mm3_valid_list_name("a;rm"), "shell metacharacter refused");
ok(&mm3_valid_domain("example.com"), "domain ok");
ok(&mm3_valid_domain("sub.ex-ample.co.uk"), "subdomain ok");
ok(!&mm3_valid_domain("localhost"), "single label refused");
ok(!&mm3_valid_domain("ex ample.com"), "space in domain refused");
ok(!&mm3_valid_domain("example.com/../x"), "path in domain refused");
is(&mm3_list_id("News", "Example.COM"), "news.example.com", "list id");

# --- Create: domain is created on demand, settings and owner applied
is(&mm3_create_list("news", "example.com", "Our news", "en",
		    "owner\@example.com"), undef, "create list ok");
my $st = $fake->load_state();
ok($st->{domains}->{"example.com"}, "Mailman domain created");
my $l = $st->{lists}->{"news.example.com"};
ok($l, "list exists");
is($l->{config}->{description}, "Our news", "description set");
is($l->{config}->{preferred_language}, "en", "language set");
is_deeply($st->{members}->[0], { list_id => "news.example.com",
				 subscriber => "owner\@example.com",
				 role => "owner" }, "owner added");

# Same name in a second domain, and a name with dots
is(&mm3_create_list("news", "example.net"), undef, "same name, other domain");
is(&mm3_create_list("team.updates", "example.com"), undef, "name with dots");

# Inventory
my ($lists, $err) = &mm3_list_lists();
is($err, undef, "inventory ok");
is_deeply([ sort map { $_->{fqdn_listname} } @$lists ],
	  [ "news\@example.com", "news\@example.net",
	    "team.updates\@example.com" ], "all lists listed");
($lists) = &mm3_list_lists("example.net");
is(scalar(@$lists), 1, "per-domain inventory");

# Existing domain is not re-created
$fake->clear_requests();
is(&mm3_create_list("other", "example.com"), undef, "create in existing domain");
ok(!grep({ $_->{method} eq "POST" && $_->{path} eq "/3.1/domains" }
	 $fake->requests()), "no domain POST when it exists");

# Duplicate list reported
like(&mm3_create_list("news", "example.com"), qr/Mailing list exists/,
     "duplicate reported");

# Bad inputs never reach the API
$fake->clear_requests();
like(&mm3_create_list("bad name", "example.com"), qr/Invalid list name/,
     "bad name refused");
like(&mm3_create_list("ok", "bad/dom"), qr/Invalid domain/, "bad domain refused");
like(&mm3_create_list("ok", "example.com", undef, "en;x"), qr/Invalid language/,
     "bad language refused");
like(&mm3_create_list("ok", "example.com", undef, undef, "a b\@c"),
     qr/Invalid owner/, "bad owner refused");
my @reqs = $fake->requests();
is(scalar(@reqs), 0, "no requests for invalid input");

# Failure after creation removes the half-made list
$st = $fake->load_state();
$st->{fail}->{"POST /3.1/members"} = [ 400, "Bad subscriber" ];
$fake->save_state($st);
like(&mm3_create_list("half", "example.com", undef, undef, "o\@example.com"),
     qr/Bad subscriber/, "owner failure reported");
$st = $fake->load_state();
ok(!$st->{lists}->{"half.example.com"}, "half-created list removed");
delete($st->{fail}->{"POST /3.1/members"});
$fake->save_state($st);

# Delete
is(&mm3_delete_list("news", "example.net"), undef, "delete ok");
$st = $fake->load_state();
ok(!$st->{lists}->{"news.example.net"}, "list gone");
ok($st->{lists}->{"news.example.com"}, "same name in other domain kept");
like(&mm3_delete_list("news", "example.net"), qr/404/, "deleting again is 404");
like(&mm3_delete_list("../x", "example.com"), qr/Invalid list name/,
     "traversal in delete refused");

done_testing();
