\
\ PAINT-TESTS.f
\
\ Tests for inc/PAINT.f -- the flood fill and its queue of seeds.
\
\ It draws on LAYER11, where a pixel is a bit of the ULA screen at
\ $4000, so the figures are written and checked a byte at a time. Only
\ the first third of the screen is used: there row r, column byte c is
\ at $4000 + (r mod 8) * 256 + (r / 8) * 32 + c.
\ The checks run before anything is printed: the text goes on the same
\ screen.
\
\ In the headless emulator: python emu/test_paint.py, which also runs
\ the figures (a real screen is not needed to read $4000-$47FF).
\ About 4 minutes there, 3 of them to load the libraries.
\ Passed there and on MAME (DOES, real NextZXOS), 2026-12-24.
\

NEEDS LAYER11-GRAPHICS
NEEDS LAYER12                   \ to go back to the usual screen
NEEDS PAINT
NEEDS TESTING

MARKER TESTING-TASK

DECIMAL                         \ lib/testing.f leaves BASE in HEX

: ROW-ADDR  ( r -- a )          \ first byte of row r, r = 0..63
    DUP 7 AND 256 *  SWAP 8 / 32 * +  $4000 +
;

: ROW-FILL  ( r b -- )          \ the 32 bytes of row r all to b
    SWAP ROW-ADDR 32 ROT FILL
;

\ CLS is for the attributes; the pixels are zeroed by hand because the
\ headless emulator answers CLS without touching the screen memory, and
\ the second figure would be drawn over the first (found 2026-12-24)
: FRESH  ( -- )
    LAYER11 CLS
    $4000 $1800 0 FILL
;

: ROWS#  ( r2 r1 b -- n )       \ bytes equal to b in rows r1..r2-1
    0 2SWAP DO                  ( b n )
        I ROW-ADDR 32 + I ROW-ADDR DO
            OVER I C@ = IF 1+ THEN
        LOOP
    LOOP
    SWAP DROP
;

\ ---------------------------------------------------------------------------
\ 1. A dither: rows 0-31, a dot every other pixel on the odd rows ($55),
\ closed below by a line on row 32. Every dot row has 128 free runs, so
\ 128 seeds. The stack PAINT had until 2026-12-24 filled up here (2048
\ seeds) and left 2544 pixels free; the queue needs 255. About 4000
\ seeds go through it, so head and tail also go round the page once.
\ ---------------------------------------------------------------------------

: DITHER  ( -- full below )
    FRESH
    32 0 DO  I  I 1 AND IF $55 ELSE 0 THEN  ROW-FILL  LOOP
    32 $FF ROW-FILL
    0 0 PAINT
    32 0 $FF ROWS#              \ all of them: 32 rows of 32 bytes
    64 33 0 ROWS#               \ nothing leaked under the line
;

\ ---------------------------------------------------------------------------
\ 2. A closed box inside the area: rows 8-23 of byte columns 10-12. The
\ fill goes all round it and must not enter: column 11 stays 0 on the
\ 14 inner rows, with the two sides, $80 and $01, as they were drawn.
\ ---------------------------------------------------------------------------

: BOX  ( -- full inner left right )
    FRESH
    32 $FF ROW-FILL
    8 ROW-ADDR 10 +  3 $FF FILL
    23 ROW-ADDR 10 + 3 $FF FILL
    23 9 DO
        $80 I ROW-ADDR 10 + C!
        $01 I ROW-ADDR 12 + C!
    LOOP
    0 0 PAINT
    32 0 $FF ROWS#              \ 1024 less 14 rows of 3 bytes: 982
    32 0 0   ROWS#
    32 0 $80 ROWS#
    32 0 $01 ROWS#
;

\ ---------------------------------------------------------------------------
\ 3. The queue by itself, with no drawing
\ ---------------------------------------------------------------------------

: Q-RESET  ( -- )
    0 PAINT-HEAD !  0 PAINT-TAIL !  0 PAINT-LEN !
;

: Q-ORDER  ( -- x y tf x y tf ff )      \ first in, first out
    PAINT-ALLOC Q-RESET
    1 2 PAINT-PUSH  3 4 PAINT-PUSH
    PAINT-POP PAINT-POP PAINT-POP
    PAINT-FREE
;

\ the last slot of the page, then the first: the wrap of both ends
: Q-WRAP  ( -- x y tf x y tf head tail )
    PAINT-ALLOC Q-RESET
    PAINT-MAX 4 -  DUP PAINT-HEAD !  PAINT-TAIL !
    5 6 PAINT-PUSH  7 8 PAINT-PUSH
    PAINT-POP PAINT-POP
    PAINT-HEAD @ PAINT-TAIL @
    PAINT-FREE
;

\ 2048 seeds fit; one more is dropped and overwrites nothing
: Q-FULL  ( -- len x y tf )
    PAINT-ALLOC Q-RESET
    2049 0 DO  I 9 PAINT-PUSH  LOOP
    PAINT-LEN @
    PAINT-POP
    PAINT-FREE
;

T{ DITHER -> 1024 992 }T
T{ BOX -> 982 14 14 14 }T
T{ Q-ORDER -> 1 2 -1 3 4 -1 0 }T
T{ Q-WRAP -> 5 6 -1 7 8 -1 4 4 }T
T{ Q-FULL -> 8192 0 9 -1 }T

LAYER12
CR .( PAINT-TESTS done. Type TESTING-TASK to unload. ) CR
