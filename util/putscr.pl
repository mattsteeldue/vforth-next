#!/usr/bin/perl

=pod

 putscr.pl

 Small utility to put into !Blocks-64.bin one or more 1K Screens 
 using a suitable text file (one Screen is two Blocks).
 
 This is the reverse operation performed by blocks2txt.pl script
 
 For example: 
 
    perl  putscr.pl  Standard_Messages.txt  !Blocks-64.bin
    
 restores the Screens that contain the standard messages: each one goes
 where its own "Scr# n" heading says, that is Screens 2 to 8.

 An optional third parameter moves the text elsewhere: the headings are
 then ignored, the first Screen of the text goes to Screen n, the second
 one to n+1 and so on. For example

    perl  putscr.pl  my-screen.txt  !Blocks-64.bin  12

 DO NOT give the number 4 with Standard_Messages.txt, as this page used to
 say. It was harmless while that file began with Screen 4. It now begins
 with Screen 2 (the negative messages, -31 to -1), so a 4 would shift all
 the messages by two Screens and overwrite Screens 9 and 10 as well.

 The whole text is checked before anything is written: on any error the
 block file is left untouched.

=cut

use strict ;
use warnings ;

my $source_filename  = shift ;
my $block_filename = shift ;
my $desc_screen_number = shift || 0 ;   # :dbolli:20210414 destination Screen

die "Usage: $0 <source> <block-file> [n]\n" if not $block_filename;
die "Wrong Screen number $desc_screen_number\n" if $desc_screen_number !~ /^\d+$/ ;

# -s is the size in bytes. The file must never change size: vForth finds a
# BLOCK by its position only.
my $block_size = -s $block_filename ;
die "$block_filename not found.\n" if not $block_size ;

# ---- First pass: read and check the text, write nothing ----

my @screens     = () ;      # list of [ heading number, destination, 1K text ]
my $heading     = undef ;   # Screen being read, undef between two Screens
my @screen_data = () ;      # its lines so far

open( F, '<', $source_filename )|| die "$source_filename not found.\n" ;
while( my $line = <F> ) {
    # chomp would leave the CR of a text saved with Windows line endings,
    # and the CR would end up inside the Screen
    $line =~ s/[\r\n]+$// ;

    # \d+ and not \d{1,4}: Screens go up to 16383, and four digits only 
    # would take "Scr# 10004" for Screen 1000
    if ( $line =~ /^\s*(?:Screen|Scr)#\s*(\d+)/ ) {
        my $num = $1 ;
        check_complete() ;
        $heading     = $num ;
        @screen_data = () ;
    }
    # {0,64} and not {1,64}: an empty line may have lost the space after its
    # number, many editors remove trailing spaces
    elsif ( defined $heading && $line =~ /^\s{1,2}(\d{1,2})\s?(.{0,64})/ ) {
        my ( $num, $str ) = ( $1, $2 ) ;
        die "Screen# $heading: found line $num instead of " . @screen_data 
          . " at line $. of $source_filename. Nothing written.\n" 
            if $num != @screen_data ;
        push @screen_data, $str ;
        if ( 16 == @screen_data ) {
            add_screen() ;
            $heading = undef ;      # ignore anything up to the next heading
        }
    }
}
check_complete() ;
close F ;

die "No Screen found in $source_filename. Nothing written.\n" if not @screens ;

# ---- Second pass: write only the Screens found ----

# '+<' opens for update without emptying the file, as '>' would do: the
# other Screens are never at risk. binmode: no line-ending translation.
open( G, '+<', $block_filename )|| die "cannot write $block_filename\n" ;
binmode G ;
foreach my $s ( @screens ) {
    my ( $from, $num, $str ) = @$s ;
    seek( G, screen_offset( $num ), 0 )|| die "seek error on $block_filename\n" ;
    print G $str or die "write error on $block_filename\n" ;
    print "Screen# $num" . ( $from != $num ? "  (was $from in the text)" : '' ) . "\n" ;
}
close( G )|| die "write error on $block_filename\n" ;

print qq[File "$block_filename" re-written\n] ;


# Position of a Screen in the file. The -512 is there because BLOCK 0 is not 
# stored: the file begins with BLOCK 1, and Screen n is BLOCKs 2n and 2n+1.
sub screen_offset {
    my $num = shift ;
    return 1024 * $num - 512 ;
}


# A heading, or the end of the text, came before the 16th line.
sub check_complete {
    die "Screen# $heading: only " . @screen_data 
      . " lines instead of 16. Nothing written.\n" if defined $heading ;
}


sub add_screen {
    my $num = $desc_screen_number ? $desc_screen_number + @screens : $heading ;
    die "Screen# $num is outside $block_filename. Nothing written.\n" 
        if $num < 1 or screen_offset( $num ) + 1024 > $block_size ;
    # A64 = 64 bytes, padded with spaces: a Screen has no line endings
    push @screens, [ $heading, $num, pack( '(A64)16', @screen_data ) ] ;
}
