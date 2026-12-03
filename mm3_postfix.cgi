#!/usr/local/bin/perl
# Add Mailman 3's maps to the Postfix configuration. main.cf is backed up,
# checked with `postfix check` and restored if anything fails.

use strict;
use warnings;
our (%text, %in);

require './virtualmin-mailman-lib.pl';
&ReadParse();
&error_setup($text{'mm3postfix_err'});
&virtual_server::master_admin() || &error($text{'mm3status_ecannot'});
&get_mailman_version() >= 3 || &error($text{'mm3status_enot3'});
$ENV{'REQUEST_METHOD'} eq 'POST' || &error($text{'mm3postfix_epost'});

my ($n, $err) = &mm3_setup_postfix();
&error(&html_escape($err)) if ($err);

&ui_print_header(undef, $text{'mm3postfix_title'}, "");
print $n ? &text('mm3postfix_done', $n) : $text{'mm3postfix_none'},"<p>\n";
&ui_print_footer("mm3_status.cgi", $text{'mm3status_return'});
