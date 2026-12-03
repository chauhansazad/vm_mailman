#!/usr/local/bin/perl
# Show the state of the Mailman 3 installation. Read only.

use strict;
use warnings;
our (%text, %config);

require './virtualmin-mailman-lib.pl';
&ReadParse();
&error_setup($text{'mm3status_err'});
&virtual_server::master_admin() || &error($text{'mm3status_ecannot'});
&get_mailman_version() >= 3 || &error($text{'mm3status_enot3'});

&ui_print_header(undef, $text{'mm3status_title'}, "");
my $st = &mm3_status();

# Status cell helpers
my $good = sub { "<font color=green>".&html_escape($_[0])."</font>" };
my $bad = sub { "<font color=red>".&html_escape($_[0])."</font>" };
my $yesno = sub { $_[0] ? &$good($text{'yes'}) : &$bad($text{'no'}) };

# Services
print &ui_table_start($text{'mm3status_services'}, "width=100%", 2);
foreach my $u ("mailman3", "mailman3-web", "postfix", "postgresql") {
	my $s = $st->{'service'}->{$u};
	print &ui_table_row(&html_escape($u),
		$s == 1 ? &$good($text{'mm3status_running'}) :
		$s == 0 ? &$bad($text{'mm3status_stopped'}) :
			  $text{'mm3status_unknown'});
	}
print &ui_table_end();

# Mailman Core and its REST API
print &ui_table_start($text{'mm3status_core'}, "width=100%", 2);
print &ui_table_row($text{'mm3status_cfg'},
	"<tt>".&html_escape($st->{'config_file'})."</tt> ".
	($st->{'config_exists'} ? "" : &$bad($text{'mm3status_missing'})));
print &ui_table_row($text{'mm3status_rest'},
	$st->{'rest_error'} ? &$bad($st->{'rest_error'})
			    : &$good($text{'mm3status_restok'})." <tt>".
			      &html_escape($st->{'rest_url'})."</tt>");
if ($st->{'versions'}) {
	foreach my $k ("mailman_version", "python_version", "api_version") {
		print &ui_table_row($text{'mm3status_'.$k},
			&html_escape($st->{'versions'}->{$k} || ""));
		}
	print &ui_table_row($text{'mm3status_domains'},
		defined($st->{'domain_count'}) ? $st->{'domain_count'} : "-");
	print &ui_table_row($text{'mm3status_lists'},
		defined($st->{'list_count'}) ? $st->{'list_count'} : "-");
	}
if ($st->{'rest_default_pass'}) {
	print &ui_table_row($text{'mm3status_warn'},
		&$bad($text{'mm3status_defpass'}));
	}
print &ui_table_end();

# Postfix integration
my $pf = $st->{'postfix'};
print &ui_table_start($text{'mm3status_postfix'}, "width=100%", 2);
foreach my $k ("transport_maps", "local_recipient_maps", "relay_domains") {
	print &ui_table_row("<tt>$k</tt>", &$yesno($pf->{$k}));
	}
print &ui_table_row("<tt>recipient_delimiter</tt>",
	defined($pf->{'recipient_delimiter'}) &&
	$pf->{'recipient_delimiter'} =~ /\+/ ?
		&$good($pf->{'recipient_delimiter'}) :
		&$bad($pf->{'recipient_delimiter'} || $text{'mm3status_unset'}));
print &ui_table_row($text{'mm3status_lmtpmap'}, &$yesno($pf->{'lmtp_map_file'}));
print &ui_table_end();
if (grep { !$pf->{$_} } ("transport_maps", "local_recipient_maps",
			  "relay_domains")) {
	print &ui_form_start("mm3_postfix.cgi", "post");
	print $text{'mm3status_pfixdesc'},"<p>\n";
	print &ui_form_end([ [ undef, $text{'mm3status_pfix'} ] ]);
	}

# Web interface
print &ui_table_start($text{'mm3status_web'}, "width=100%", 2);
print &ui_table_row($text{'mm3status_webcmd'},
	$st->{'web_cmd'} ? "<tt>".&html_escape($st->{'web_cmd'})."</tt>"
			 : &$bad($text{'mm3status_missing'}));
print &ui_table_row($text{'mm3status_websock'},
	($st->{'web_sock'} ? "<tt>".&html_escape($st->{'web_sock'})."</tt> "
			   : "").
	&$yesno($st->{'web_sock_exists'}));
print &ui_table_end();

&ui_print_footer("", $text{'index_return'});
