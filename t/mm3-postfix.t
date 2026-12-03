#!/usr/bin/env perl
# Unit tests for the Mailman 3 Postfix merge in mailman3-lib.pl. The Webmin
# postfix module is replaced by a stub that edits a temporary main.cf.
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use FindBin;

my ($webmin) = grep { $_ && -r "$_/web-lib-funcs.pl" }
	($ENV{'WEBMIN_ROOT'}, "/usr/share/webmin", "/usr/libexec/webmin");
plan(skip_all => "Webmin core not found, set WEBMIN_ROOT") if (!$webmin);

our (%config, %gconfig, $module_var_directory, $module_config_directory);
require "$webmin/web-lib-funcs.pl";
require "$FindBin::Bin/../mailman3-lib.pl";

# --- Pure merge logic
is(&mm3_postfix_merge_value("", "", "hash:/m"), "hash:/m", "empty gets map");
is(&mm3_postfix_merge_value("hash:/etc/postfix/transport", undef, "hash:/m"),
   "hash:/etc/postfix/transport, hash:/m", "appended to existing");
is(&mm3_postfix_merge_value("a, hash:/m", undef, "hash:/m"), undef,
   "already present");
is(&mm3_postfix_merge_value("a hash:/m b", undef, "hash:/m"), undef,
   "present with space separators");
is(&mm3_postfix_merge_value('$virtual_maps', "hash:/m", "hash:/m"), undef,
   "present via variable expansion");
is(&mm3_postfix_merge_value('proxy:unix:passwd.byname $alias_maps',
			    "proxy:unix:passwd.byname hash:/etc/aliases",
			    "hash:/m"),
   'proxy:unix:passwd.byname $alias_maps, hash:/m',
   "variables kept unexpanded");
is(&mm3_postfix_merge_value("a, ", undef, "hash:/m"), "a, hash:/m",
   "trailing separator tidied");
is(&mm3_postfix_merge_value("hash:/mx", undef, "hash:/m"), "hash:/mx, hash:/m",
   "prefix match is not a match");

# --- Stub postfix module
my $tmp = tempdir(CLEANUP => 1);
$module_var_directory = "$tmp/var";
mkdir($module_var_directory);
$config{'mailman_var'} = "/var/lib/mailman3";
our %calls;
our $check_error;
our %defaults = ( 'local_recipient_maps' => 'proxy:unix:passwd.byname $alias_maps',
		  'relay_domains' => '', 'transport_maps' => '' );
{
	no warnings 'redefine';
	*main::foreign_check = sub { 1 };
	*main::foreign_require = sub { 1 };
	*main::webmin_log = sub { $calls{'log'}++ };
	}
%postfix::config = ( 'postfix_config_file' => "$tmp/main.cf" );
sub postfix::read_main
{
my %v;
open(my $fh, "<", "$tmp/main.cf") || return \%v;
while(<$fh>) { $v{$1} = $2 if (/^(\S+)\s*=\s*(.*?)\s*$/); }
close($fh);
return \%v;
}
sub postfix::lock_postfix_files { $calls{'lock'}++ }
sub postfix::unlock_postfix_files { $calls{'unlock'}++ }
sub postfix::get_current_value { postfix::read_main()->{$_[0]} }
sub postfix::get_default_value { $defaults{$_[0]} }
sub postfix::get_real_value
{
my $v = postfix::read_main()->{$_[0]};
$v = $defaults{$_[0]} if (!defined($v));
$v =~ s/\$alias_maps/hash:\/etc\/aliases/;
return $v;
}
sub postfix::set_current_value
{
my ($n, $v) = @_;
my $f = "$tmp/main.cf";
open(my $fh, "<", $f); my @l = <$fh>; close($fh);
my $done = 0;
foreach (@l) { if (/^\Q$n\E\s*=/) { $_ = "$n = $v\n"; $done = 1; } }
push(@l, "$n = $v\n") if (!$done);
open($fh, ">", $f); print $fh @l; close($fh);
$calls{'set'}++;
}
sub postfix::check_postfix { $check_error }
sub postfix::reload_postfix { $calls{'reload'}++; return undef }

sub write_main
{
open(my $fh, ">", "$tmp/main.cf") || die;
print $fh @_;
close($fh);
}
sub read_main_text
{
open(my $fh, "<", "$tmp/main.cf"); local $/; my $t = <$fh>; close($fh);
return $t;
}

my $orig = "myhostname = mail.example.com\n".
	   "transport_maps = hash:/etc/postfix/transport\n".
	   "virtual_alias_maps = hash:/etc/postfix/virtual\n";
&write_main($orig);

# First run: appends, keeps unrelated settings, backs up, reloads
my ($n, $err) = &mm3_setup_postfix();
is($err, undef, "setup ok");
is($n, 3, "three parameters changed");
my $m = postfix::read_main();
is($m->{'transport_maps'},
   "hash:/etc/postfix/transport, hash:/var/lib/mailman3/data/postfix_lmtp",
   "transport_maps appended");
is($m->{'local_recipient_maps'},
   'proxy:unix:passwd.byname $alias_maps, hash:/var/lib/mailman3/data/postfix_lmtp',
   "local_recipient_maps keeps default and variable");
is($m->{'relay_domains'}, "hash:/var/lib/mailman3/data/postfix_domains",
   "relay_domains set");
is($m->{'virtual_alias_maps'}, "hash:/etc/postfix/virtual", "unrelated kept");
is($m->{'myhostname'}, "mail.example.com", "hostname kept");
my @backups = glob("$tmp/var/backups/postfix/main.cf.*");
is(scalar(@backups), 1, "one backup made");
my $btext = do { open(my $bfh, "<", $backups[0]); local $/; <$bfh> };
is($btext, $orig, "backup has the original content");
is((stat("$tmp/var/backups/postfix"))[2] & 07777, 0700, "backup dir is 0700");
is($calls{'reload'}, 1, "postfix reloaded once");
is($calls{'lock'}, $calls{'unlock'}, "locks balanced");

# Second run: nothing to do, no backup, no reload
%calls = ();
($n, $err) = &mm3_setup_postfix();
is($n, 0, "idempotent: no changes");
is($err, undef, "idempotent: no error");
@backups = glob("$tmp/var/backups/postfix/main.cf.*");
is(scalar(@backups), 1, "no extra backup");
ok(!$calls{'reload'}, "no reload when unchanged");
is($calls{'lock'}, $calls{'unlock'}, "locks balanced when unchanged");

# Failed check: original restored, no reload
&write_main($orig);
%calls = ();
$check_error = "fatal: bad map";
($n, $err) = &mm3_setup_postfix();
like($err, qr/postfix check failed.*bad map.*restored/s, "check failure reported");
is(&read_main_text(), $orig, "main.cf restored after failed check");
ok(!$calls{'reload'}, "no reload after failed check");
is($calls{'lock'}, $calls{'unlock'}, "locks balanced after failure");
$check_error = undef;

# set_current_value dying (Webmin &error) is caught and rolled back
{
	no warnings 'redefine';
	my $real = \&postfix::set_current_value;
	my $count = 0;
	local *postfix::set_current_value = sub {
		$real->(@_);
		die "postconf failed\n" if (++$count == 2);
		};
	%calls = ();
	($n, $err) = &mm3_setup_postfix();
	like($err, qr/Failed to update.*postconf failed/s, "die during set caught");
	is(&read_main_text(), $orig, "main.cf restored after partial change");
	}

done_testing();
