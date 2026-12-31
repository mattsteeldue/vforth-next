\
\ OVERLAY-TESTS.f
\
\ Tests for lib/OVERLAY.f, inc/system-relocate.f and the page of MMU6
\ kept by lib/STREAM.f.
\
\ Needs the real NextZXOS: run it on MAME, CSpect or the Next, DOES
\ or .vforth. The part that needs no streams nor files is run headless by
\ emu/test_overlay.py. Writes c:/ovltest.bin and deletes it at the end;
\ uses stream 4.
\
\ A wrong page after a call would normally crash at once, since the next
\ cell of the thread is read from the window. The sums of the pages at
\ the end see the other case: a routine that borrows MMU6, writes there
\ and puts the page back.
\

NEEDS STREAM
NEEDS S"
NEEDS F_UNLINK
NEEDS [']
NEEDS THROW

\ it runs SYSTEM-DOWN
NEEDS OVERLAY
NEEDS CATCH                     \ after it, to know of the pages

MARKER TESTING-TASK

    NEEDS TESTING

DECIMAL

0 4 OVL-BANK 255 AND CONSTANT OV-PAGES0         \ 8K pages free before

\ the page really mapped is the one that should be
$56 REG@ CONSTANT OV-HOME               \ no overlay runs now
: OV-COUNT ( -- n )  OVL-LAST @ OVL-TABLE - 6 / ;
: OV-MMU? ( -- f )  $56 REG@  OVL-PAGE-PTR C@ = ;

\ the inner interpreter in use
CODE OV-IX ( -- a )
    $DD C, $E5 C,                       \ push ix
    $DD C, $E9 C,                       \ jp (ix)
    SMUDGE

\ a resident word that maps a page of its own, as Forth words do it
: OV-PEEK ( page -- n )  $56 REG!  $C000 @ ;


\ s' = s*3 + n: unlike a plain sum it sees two cells exchanged, and 3
\ being odd no single change can be lost
: OV-MIX ( s n -- s' )  SWAP DUP 2* + + ;
: OV-SUM ( a n -- s )           \ n bytes, even
    0 -ROT BOUNDS DO  I @ OV-MIX  2 +LOOP ;

\ through MMU7, so that the window is not disturbed
: PAGE-SUM ( page -- s )
    MMU7@ >R  MMU7!
    0  4096 0 DO  I 2* $E000 + @ OV-MIX  LOOP
    R> MMU7! ;

\ _________________________________________________________
\
\ Overlay A: calls to the system, made from the window

OVERLAY OV-A

CREATE A-BUF  600 ALLOT  A-BUF 600 ERASE        \ more than a sector
CREATE A-NAME ," c:/ovltest.bin"
CREATE A-ROOT ," c:/"
CREATE A-ALL  ," *"

: SQ ( n -- n*n )  DUP * ;      \ the same name is in overlay B
: A-SQ  SQ ;

: A-WRITE ( -- n f )
    600 0 DO  I 7 * A-BUF I + C!  LOOP
    A-NAME 1+ PAD 14 F_OPEN  44 ?ERROR  >R      \ $0C + $02: new, write
    A-BUF 600 R@ F_WRITE
    R> F_CLOSE DROP  A-BUF 600 ERASE ;
: A-READ ( -- s n f )
    A-NAME 1+ PAD 1 F_OPEN  44 ?ERROR  >R
    A-BUF 600 R@ F_READ
    R> F_CLOSE DROP
    A-BUF 600 OV-SUM -ROT  A-BUF 600 ERASE ;
: A-DIR ( -- n f )              \ n is 1 for an entry read
    A-ROOT 1+ F_OPENDIR 39 ?ERROR >R
    PAD  A-ALL 1+  R@ F_READDIR
    R> F_CLOSE DROP ;
: A-TAKE ( -- f )               \ take a page and give it back
    0 1 OVL-BANK  DUP 3 OVL-BANK =  ;
: A-BLOCKS ( -- s )             \ ten BLOCKs, more than the buffers
    0  18 8 DO  I BLOCK @ OV-MIX  LOOP ;
: A-FRAMES ( -- f )  50 0 DO  1FRAME  LOOP  OV-MMU? ;

\ OPEN# CLOSE# and INKEY# called directly: STREAM puts our page back
: A-OPEN ( -- ior )  S" o>c:/ovltest.bin" 4 OPEN# ;
\ 1000 characters, 48 to 111 again and again: some write a sector. The
\ core loses the page at every one, OVL-NEXT maps it back.
CREATE A-TEXT ," 0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVW"
: A-OUT ( -- )
    4 SELECT
    15 0 DO
." 0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\]^_`abcdefghijklmno"
    LOOP
    A-TEXT 1+ 20 TYPE           \ from the window
    40 20 DO  I 48 + EMITC  LOOP
    VIDEO ;
: A-IN ( -- n ior )             \ how many come back as they were
    S" c:/ovltest.bin" 4 OPEN# DROP
    0  1000 0 DO
        4 INKEY# 0= SWAP  I 63 AND 48 +  =  AND  IF 1+ THEN
    LOOP
    4 CLOSE# ;
: A-CLOSE ( -- ior )  4 CLOSE# ;

: A-NEEDS ( -- cccc )  NEEDS ;  \ loads a file while A waits
: A-RUN ( n xt -- n' )  EXECUTE ;
: A-THROW ( n -- )  THROW ;
: A-MMU ( -- f )  OV-MMU? ;
: A-IX ( -- a )  OV-IX ;
: A-PEEK ( page -- n f )  ['] OV-PEEK MMU6-EXECUTE  OV-MMU? ;

END-OVERLAY
EXPORT A-SQ     EXPORT A-WRITE  EXPORT A-READ   EXPORT A-DIR
EXPORT A-TAKE   EXPORT A-BLOCKS EXPORT A-FRAMES EXPORT A-OPEN
EXPORT A-OUT    EXPORT A-IN     EXPORT A-CLOSE  EXPORT A-NEEDS
EXPORT A-RUN    EXPORT A-THROW  EXPORT A-MMU
EXPORT A-IX     EXPORT A-PEEK
FORTH

\ _________________________________________________________
\
\ Overlay B: NEEDS while compiling, and calls back into A

OVERLAY OV-B

NEEDS WITHIN                    \ a file loaded into the window
VARIABLE B-VAR  0 B-VAR !
: SQ ( n -- n*n+1 )  DUP * 1+ ; \ not the SQ of A
: B-SQ  SQ ;
: B-WHERE ( -- f )              \ true if WITHIN is in the window
    ['] WITHIN  $C000 $E000 WITHIN ;
: B-UP ( -- n )  1 B-VAR +!  B-VAR @ ;
: B-ZERO ( -- )  0 B-VAR ! ;
: B-LEAF ( n -- n' )  A-SQ SQ ; \ B, A, B, A and back again
: B-LOOP ( -- s )
    0  5 0 DO  I ['] A-SQ A-RUN  SQ +  LOOP ;
: B-CATCH ( n -- n f )          \ THROW from A, caught in B
    ['] A-THROW CATCH  DUP IF NIP THEN  OV-MMU? ;

END-OVERLAY
EXPORT B-SQ     EXPORT B-WHERE  EXPORT B-UP     EXPORT B-ZERO
EXPORT B-LEAF   EXPORT B-LOOP   EXPORT B-CATCH
FORTH

OVL-TABLE  8 + @ CONSTANT PAGE-A
OVL-TABLE 14 + @ CONSTANT PAGE-B
PAGE-A PAGE-SUM CONSTANT SUM-A
PAGE-B PAGE-SUM CONSTANT SUM-B

: R-WANT ( -- s )               \ what A-READ must find in the file
    0  300 0 DO                 \ cell I: bytes 2I and 2I+1
        I 2* 7 * 255 AND  I 2* 1+ 7 * 255 AND  256 * +  OV-MIX
    LOOP ;
: R-BLOCKS ( -- s )
    0  18 8 DO  I BLOCK @ OV-MIX  LOOP ;
CREATE R-NAME ," c:/ovltest.bin"

\ _________________________________________________________

TESTING \ SYSTEM-RELOCATE, before anything else has run

T{ LIMIT @ -> $BFF0 }T
T{ LIMIT @ FIRST @ - -> 516 7 * }T
T{ $12 +ORIGIN @ -> S0 @ }T
T{ $2E +ORIGIN @ -> R0 @ }T
T{ HERE S0 @ U< -> -1 }T        \ one zone, dictionary then stack

TESTING \ calls, names and variables

T{ 5 A-SQ -> 25 }T
T{ 5 B-SQ -> 26 }T
T{ 3 ' B-LEAF A-RUN -> 82 }T
T{ B-LOOP -> 359 }T             \ 0 1 16 81 256 plus 1 each
T{ B-UP DROP B-UP -> 2 }T
T{ B-WHERE -> -1 }T
T{ A-MMU -> -1 }T
T{ $56 REG@ -> OV-HOME }T

TESTING \ the two inner interpreters

T{ OV-IX -> (NEXT) }T
T{ A-IX -> $BFF0 }T
T{ OV-IX -> (NEXT) }T
T{ PAGE-B A-PEEK -> PAGE-B OV-PEEK -1 }T
OVL-OFF                         \ after the OV-PEEK at the prompt

TESTING \ THROW across overlays, then to the prompt's page

\ CATCH puts back the depth it found: the 7 under the xt is one cell of
\ no meaning after a THROW, so it is dropped
: OV-CATCH ( n xt -- n' )  CATCH DUP IF NIP THEN ;
T{ 7 B-CATCH -> 7 -1 }T
T{ 0 B-CATCH -> 0 -1 }T
T{ 7 ' A-THROW OV-CATCH -> 7 }T
T{ $56 REG@ -> OV-HOME }T
T{ OV-IX -> (NEXT) }T

TESTING \ files, directory, BLOCK, IDE_BANK, interrupts

T{ A-WRITE -> 600 0 }T
T{ A-READ -> R-WANT 600 0 }T
T{ A-DIR -> 1 0 }T
T{ A-BLOCKS -> R-BLOCKS }T
T{ A-TAKE -> -1 }T
T{ A-FRAMES -> -1 }T

TESTING \ streams

T{ A-OPEN -> 0 }T
A-OUT
T{ A-CLOSE -> 0 }T
T{ A-IN -> 1000 0 }T
T{ R-NAME 1+ F_UNLINK -> 0 }T

TESTING \ NEEDS run by an overlay

A-NEEDS BETWEEN
CR
T{ 5 1 9 BETWEEN 0= -> 0 }T

TESTING \ the pages hold what they held

B-ZERO
T{ PAGE-A PAGE-SUM -> SUM-A }T
T{ PAGE-B PAGE-SUM -> SUM-B }T

TESTING \ OVERLAY-ABORT leaves no trace

VARIABLE OV-H   VARIABLE OV-HP   VARIABLE OV-V
HERE OV-H !   HP @ OV-HP !   VOC-LINK @ OV-V !
OVERLAY OV-C
: C-WORD 1 ;
OVERLAY-ABORT
T{ HERE HP @ VOC-LINK @ -> OV-H @ OV-HP @ OV-V @ }T
T{ OV-COUNT -> 2 }T
T{ $56 REG@ -> OV-HOME }T
T{ 5 A-SQ -> 25 }T              \ the stubs work again

TESTING \ a MARKER that removes an overlay: its page is freed later

MARKER OV-GONE
OVERLAY OV-D
: D-WORD 4 ;
END-OVERLAY
EXPORT D-WORD
FORTH
T{ D-WORD -> 4 }T
T{ OV-COUNT -> 3 }T
NEEDS .OVERLAYS
.OVERLAYS
OV-GONE
HERE OVL-SWEEP
T{ OV-COUNT -> 2 }T

TESTING \ the pages go back to NextZXOS

OVERLAY-DONE
T{ 0 4 OVL-BANK 255 AND -> OV-PAGES0 }T

CR .( OVERLAY-TESTS done ) CR
