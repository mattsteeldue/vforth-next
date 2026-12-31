\
\ 076-overlays.f
\ Overlays: the modules of a big program compiled in 8K pages of RAM of
\ their own, that take turns at the same addresses.  A first overlay, then
\ a second one that calls it; the data they share; the list of what is
\ loaded; the traps; and how to divide a real program into files.
\
\ vForth-specific notes:
\   - The window is MMU6, $C000-$DFFF.  To free it NEEDS OVERLAY moves the
\     stacks, the user variables and the block buffers below $C000: they
\     stay there after NEWTASK too (section 7).
\   - It works in the dot-command .vforth as well.
\   - FLOATING, ASSEMBLER, INTERRUPTS and STREAM must be loaded before
\     OVERLAY, never inside an overlay.
\
\ no Brodie counterpart (vForth extension)
\ Reference: sec.3.18
\
\ Load from a clean session:
\   NEEDS TUTORIAL
\   076 TUTORIAL
\ To unload and reload interactively:
\   NEWTASK
\   076 TUTORIAL
\
\ Run it with:  5 .BOTH
\

MARKER NEWTASK

CR
.( --- Tutorial 076: overlays loaded.     ) CR
.(     Type NEWTASK to unload.            ) CR

NEEDS OVERLAY
NEEDS .OVERLAYS

\ =========================================================================
\ 1. When the dictionary is not enough
\ =========================================================================
\
\ The names of your words are in the heap, 64K of it.  Their code is in the
\ dictionary, and there the room is about 20K at start-up: a big program
\ fills it.  The Next has much more RAM, but the Z80 sees 64K at a time.
\
\ An overlay is a part of the program compiled in an 8K page of its own.
\ All the overlays run at the same addresses, the window, and vForth puts
\ there the page of the one that is needed.
\
\ It is not free: NEEDS OVERLAY takes about 9000 bytes of the dictionary,
\ mostly for what it moves out of the window.  Each overlay gives back up to
\ 8K, so the gain begins with the second one.  The two small ones below only
\ show how it is done.
\
\   NEEDS UNUSED
\   UNUSED U.                   bytes left in the dictionary

\ =========================================================================
\ 2. Data for everybody: before the first overlay
\ =========================================================================
\
\ What several modules use stays in the normal dictionary, always visible.
\ Define it first, so that every overlay finds it.

VARIABLE TOTAL

\ =========================================================================
\ 3. The first overlay
\ =========================================================================
\
\   OVERLAY cccc    take a page; from here on the code goes there and the
\                   names go in a new vocabulary cccc
\   END-OVERLAY     back to the normal dictionary
\   EXPORT cccc     make one word of that overlay callable from anywhere
\   FORTH           back to the usual vocabulary: never forget it

OVERLAY SQUARES

: POWER  ( n -- n*n )  DUP * ;          \ private: no EXPORT for it

: .SQUARES  ( n -- )  0 ?DO  I POWER .  LOOP ;

: +SQUARES  ( n -- )                    \ the sum goes in TOTAL
    0 TOTAL !
    0 ?DO  I POWER TOTAL +!  LOOP ;

END-OVERLAY
EXPORT .SQUARES
EXPORT +SQUARES
FORTH

\   10 .SQUARES                 => 0 1 4 9 16 25 36 49 64 81
\   10 +SQUARES  TOTAL @ .      => 285
\   POWER                       => POWER? is undefined.
\
\ EXPORT leaves in the normal dictionary a small word with the same name, a
\ "stub": it puts the page in the window, runs the true word and puts the
\ previous page back.  You call it like any other word.

\ =========================================================================
\ 4. The second overlay calls the first
\ =========================================================================
\
\ POWER is defined again, and it is another word: each overlay has its own
\ vocabulary.  .BOTH calls .CUBES, in its own page, directly; and .SQUARES
\ through the stub.  While .SQUARES runs, the page of .BOTH is not in the
\ window; it is there again when .SQUARES ends.

OVERLAY CUBES

: POWER  ( n -- n*n*n )  DUP DUP * * ;

: .CUBES  ( n -- )  0 ?DO  I POWER .  LOOP ;

: .BOTH  ( n -- )
    CR ." squares " DUP .SQUARES
    CR ." cubes   " .CUBES ;

END-OVERLAY
EXPORT .CUBES
EXPORT .BOTH
FORTH

\   5 .BOTH                     => squares 0 1 4 9 16
\                                  cubes   0 1 8 27 64
\
\ An overlay can call those compiled before it.  For the opposite direction
\ define a DEFER word before the first overlay, call that one, and give it
\ its meaning with IS after the EXPORT:
\
\   NEEDS DEFER
\   NEEDS IS
\   DEFER REDRAW                before the first OVERLAY
\   ' .BOARD IS REDRAW          after EXPORT .BOARD and FORTH

\ =========================================================================
\ 5. What is loaded
\ =========================================================================
\
\   .OVERLAYS                   page, bytes used, name of each overlay
\
\ An overlay has 8192 bytes, and there can be eight.  The list tells which
\ one is nearly full and which one has room for another file.

\ =========================================================================
\ 6. What it costs, and what must stay out
\ =========================================================================
\
\ At 28 MHz a call through a stub takes about 21 microseconds more than a
\ direct one.  Nothing for a word that draws a map; too much for one called
\ for each pixel: put that one in the same overlay as the loop that calls it.
\
\ The page is in the window only while its overlay runs.  So an address
\ inside it means nothing outside.  This is wrong, and gives no message:
\
\   OVERLAY NAMES
\   CREATE HERO ," Matteo"
\   : HERO$ ( -- a n )  HERO COUNT ;
\   END-OVERLAY
\   EXPORT HERO$
\   FORTH
\   HERO$ TYPE                  prints what is there now, not the name
\
\ Export a word that does the work ( : .HERO HERO COUNT TYPE ; ) or define
\ the data before the first overlay, as TOTAL above.
\
\ These must stay out of an overlay too:
\   - interrupt routines: they run at any moment, with any page;
\   - words made with CREATE ... DOES> that other modules use;
\   - words that take something from the Return Stack of their caller: they
\     can be inside, but not exported.

\ =========================================================================
\ 7. When something goes wrong, and how to go back
\ =========================================================================
\
\ - An error while an overlay is open leaves it open.  Type OVERLAY-ABORT:
\   it goes, page and all.  Correct the source and load it again.
\ - "Can't be executed" (#17): you ran an exported word while an overlay
\   was open.  There it can be compiled, not executed.
\ - FORTH forgotten after EXPORT: POWER is still found, its page is not in
\   the window, and to run it crashes the system.
\ - "Dictionary full" (#2) from : means that the page is nearly full.
\   Divide the module in two.
\
\ NextZXOS does not take the pages back by itself, and MARKER does not know
\ of them: OVERLAY-DONE gives them back.  Here NEWTASK does it first.  The
\ new definition ends in the old one, since a word does not see its own
\ name until ; closes it.  WARNING at 0 spares the "already defined".

WARNING @  0 WARNING !
: NEWTASK  ( -- )  OVERLAY-DONE NEWTASK ;
WARNING !

\ In a program of yours NO-OVERLAY does it all: pages, stubs and library.
\ The system stays below $C000, ready for the next NEEDS OVERLAY.  To move
\ it back up, for instance before ZAP, that refuses to work otherwise:
\
\   NEWTASK
\   NEEDS SYSTEM-UP
\   SYSTEM-UP

\ =========================================================================
\ 8. A real program
\ =========================================================================
\
\ One file for each module, and one that loads them all:
\
\   MARKER GAME-TASK
\   NEEDS GRAPHICS              what everybody uses stays outside
\   NEEDS OVERLAY               early, while there is room
\   INCLUDE common.f            shared data, DEFER words
\
\   OVERLAY RULES
\     INCLUDE rules.f
\   END-OVERLAY
\   EXPORT STRIKE
\   FORTH
\
\   OVERLAY BOARD
\     INCLUDE board.f
\   END-OVERLAY
\   EXPORT .BOARD
\   FORTH
\
\   INCLUDE play.f              the main loop, in the normal dictionary
\
\ Where to cut?  Where few words are called from outside: a short list of
\ EXPORT is the sign of a good division.  The files themselves need no
\ change, and without the OVERLAY lines they still load in one piece.

\ =========================================================================
\ 9. Simple tests (requires NEEDS TESTING)
\ =========================================================================
\
\ NEEDS TESTING  DECIMAL          \ lib/testing.f leaves BASE in HEX
\ T{  10 +SQUARES  TOTAL @  ->  285  }T
\ T{   0 +SQUARES  TOTAL @  ->  0  }T
\ T{  $56 REG@  5 .BOTH  $56 REG@ =  ->  -1  }T   \ the page is back
