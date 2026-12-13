\
\ STREAM-TESTS.f
\
\ Tests for lib/STREAM.f (OPEN# CLOSE# INKEY#) and inc/inkey.f (INKEY).
\
\ Needs the real NextZXOS: run it on CSpect, MAME or the Next, not on
\ the headless emulator (it has no streams). DOES and DOT alike.
\ Writes c:/vfstest.bin and deletes it at the end; uses streams 4 and
\ 5, which must not be in use. No key must be held during the run.
\
\ What BASIC sees of the same streams (OPEN # / CLOSE # from one side,
\ the other word from the other) is not tested here: it was proved by
\ hand on MAME, planners/archive/INKEY-PLAN.md section 11.7. The cell
\ of stream 4 in STRMS ($5C1E) checked below is what both sides share.
\

NEEDS STREAM
NEEDS S"
NEEDS F_UNLINK

MARKER TESTING-TASK

    NEEDS TESTING

TESTING \ OPEN# CLOSE# INKEY# INKEY

DECIMAL

\ pages on MMU4-MMU7 before the tests: every call must put them back
$54 REG@ CONSTANT ST-MMU4
$55 REG@ CONSTANT ST-MMU5
$56 REG@ CONSTANT ST-MMU6
$57 REG@ CONSTANT ST-MMU7

\ offset of stream 4 in STRMS: 0 when the stream is closed
: ST-STRM4 ( -- n )  $5C1E @ ;

: ST-WOPEN ( -- ior )  S" o>c:/vfstest.bin" 4 OPEN# ;
: ST-ROPEN ( -- ior )  S" c:/vfstest.bin" 5 OPEN# ;
: ST-NOFILE ( -- ior )  S" i>c:/nofile.zz" 5 OPEN# ;

\ four bytes, 0 and 255 among them, written through EMITC
: ST-WRITE ( -- )
    4 SELECT  65 EMITC  0 EMITC  255 EMITC  13 EMITC  VIDEO ;

\ F_UNLINK wants a zero-terminated name: build it in PAD
: ST-DELETE ( -- f )
    S" c:/vfstest.bin" >R PAD R@ CMOVE 0 PAD R> + C! PAD F_UNLINK ;

TESTING \ open, write, close

T{ 4 CLOSE# -> 0 }T             \ closing a closed stream is no error
T{ ST-STRM4 -> 0 }T
T{ ST-WOPEN -> 0 }T
T{ ST-STRM4 0= -> 0 }T          \ open: STRMS has an offset
T{ ST-WRITE -> }T
T{ 4 CLOSE# -> 0 }T
T{ ST-STRM4 -> 0 }T

TESTING \ read back, byte 0 included, then end of file

T{ ST-ROPEN -> 0 }T
T{ 5 INKEY# -> 65 0 }T
T{ 5 INKEY# -> 0 0 }T
T{ 5 INKEY# -> 255 0 }T
T{ 5 INKEY# -> 13 0 }T
T{ 5 INKEY# NIP -> 18 }T        \ "J Invalid I/O device" past the end
T{ 5 INKEY# NIP -> 18 }T        \ and again: vForth is still here
T{ 5 CLOSE# -> 0 }T

TESTING \ errors give a code, never BASIC

T{ 9 INKEY# NIP -> 23 }T        \ "O Invalid stream": never opened
T{ 99 CLOSE# -> 23 }T
T{ ST-NOFILE -> 14 }T           \ "F Invalid file name": no such file

TESTING \ keyboard, no key held

T{ INKEY -> 0 }T
T{ 1 INKEY# -> 0 -1 }T          \ ior -1: nothing for now

TESTING \ pages put back

T{ $54 REG@ -> ST-MMU4 }T
T{ $55 REG@ -> ST-MMU5 }T
T{ $56 REG@ -> ST-MMU6 }T
T{ $57 REG@ -> ST-MMU7 }T

TESTING \ clean up

T{ ST-DELETE -> 0 }T
T{ ST-ROPEN -> 14 }T            \ the file is gone

CR .( STREAM-TESTS done ) CR

