\
\ STREAM.f
\
.( STREAM )
\
\ NextZXOS streams from vForth, as OPEN #, CLOSE # and INKEY$ # of
\ NextBASIC. Both variants, DOES and DOT (dot-command).
\
\   OPEN#  ( a n s -- ior )  open stream s on the channel string a n
\   CLOSE# ( s -- ior )      close stream s
\   INKEY# ( s -- c ior )    read one byte from stream s, never waits
\
\ ior is 0 for OK, otherwise the number BASIC keeps in ERR_NR for its
\ report, i.e. the report code minus one: 23 "O Invalid stream", 14
\ "F Invalid file name" (also a file to read that does not exist), 18
\ "J Invalid I/O device" (what reading past the end of a file gives),
\ 3 "4 Out of memory". INKEY# gives ior -1 when the stream has no byte
\ for now (a key not yet pressed): a 0 byte with ior 0 is a byte like
\ any other.
\
\     S" o>c:/test.txt" 4 OPEN# .
\     4 SELECT ." Hello" CR VIDEO
\     4 CLOSE# .
\
\ Never SELECT a stream that is not open: the ROM stops with
\ "O Invalid stream" and vForth falls back to BASIC. Plan and the tests
\ on MAME: planners/archive/INKEY-PLAN.md.
\
\ How it works. Both calls want what BASIC has when it runs: the 48K
\ ROM, RAM bank 0 at $C000 and the stack between STKEND and RAMTOP.
\ So the CODE words below run on BASIC's own stack (SP_Basic, at
\ 8 +ORIGIN, saved when vForth started), with pages 0 and 1 on MMU6
\ and MMU7, and put vForth's pages back before returning: MMU6 and MMU7
\ the pages read on entry, MMU4-MMU5 4 5 (DOES) or $28 $29 (DOT).
\ MMU6 is not always vForth's own page: after SYSTEM-DOWN it is free for
\ the user, and with lib/OVERLAY.f it may hold the very code that calls.
\ This module itself must be below $C000, never inside an overlay.
\ OPEN# and CLOSE# go through M_P3DOS ($94) with C=0 to the NextZXOS
\ calls IDE_STREAM_OPEN ($0056) and IDE_STREAM_CLOSE ($0059), which
\ answer with a code. INKEY# reads streams 0 and 1, the keyboard,
\ with INKEY (inc/inkey.f); for the others (INKEY#) calls the ROM as
\ INKEY$ # does: select
\ the stream ($1601), INPUT-AD ($15E6), give the previous channel back
\ (CHAN-FLAG, $1615). At end of file, and on any error, the ROM does
\ not return: it raises a BASIC report. INKEY# catches it, with a trap
\ on ERR_SP in DOES and the handler of M_ERRH ($95) in the DOT.
\

NEEDS INKEY

MARKER NO-STREAM

\ true in the dot-command, whose ORIGIN is $2000
0 +ORIGIN $2000 = CONSTANT STREAM-DOT?

\ the compiling helpers below build the CODE words of either variant

\ call a 48K ROM routine: call a, or in the DOT di rst $18 dw a ei
: (STREAM-ROM,) ( a -- )
    STREAM-DOT? IF  $F3 C, $DF C, , $FB C,  ELSE  $CD C, ,  THEN ;

\ nextreg r, v
: (STREAM-NR,) ( v r -- )
    $ED C, $91 C, C, C, ;

\ di, BASIC's pages 0 1 on MMU6 MMU7
: (STREAM-BASIC,) ( -- )
    $F3 C,                      \ di
    0 $56 (STREAM-NR,)          \ nextreg $56, 0
    1 $57 (STREAM-NR,) ;        \ nextreg $57, 1

\ the page found on MMU6, for (STREAM-FORTH,)
VARIABLE STREAM-MMU6

\ di, vForth's pages back: MMU7 = A, MMU6 as found by (STREAM-MMU7,),
\ MMU5-MMU4 of the variant. A is lost.
: (STREAM-FORTH,) ( -- )
    $F3 C,                      \ di
    $ED C, $92 C, $57 C,        \ nextreg $57, a
    $3A C, STREAM-MMU6 ,        \ ld a, (STREAM-MMU6)
    $ED C, $92 C, $56 C,        \ nextreg $56, a
    STREAM-DOT? IF  $29 $28  ELSE  5 4  THEN
    $54 (STREAM-NR,)  $55 (STREAM-NR,) ;

\ A = page on MMU7 (the heap page), with interrupts disabled; the page
\ on MMU6 goes in STREAM-MMU6. To be used on entry, before
\ (STREAM-BASIC,). A NextReg is read by writing its number to port
\ $243B and reading $253B: only B changes between the two.
: (STREAM-MMU7,) ( -- )
    $F3 C,                      \ di
    $01 C, $243B ,              \ ld bc, $243B
    $3E C, $56 C,               \ ld a, $56
    $ED C, $79 C,               \ out (c), a
    $04 C,                      \ inc b
    $ED C, $78 C,               \ in a, (c)
    $32 C, STREAM-MMU6 ,        \ ld (STREAM-MMU6), a
    $05 C,                      \ dec b
    $3E C, $57 C,               \ ld a, $57
    $ED C, $79 C,               \ out (c), a
    $04 C,                      \ inc b
    $ED C, $78 C, ;             \ in a, (c)

\ P3DOS0 ( n1 n2 n3 n4 id -- n5 n6 n7 n8 f )
\ as M_P3DOS of the core (n1..n3 = HL DE BC, n4 = A, n5..n8 = HL DE BC
\ A, f = 0 ok, 1 error), but with C=0 and on BASIC's stack.
CODE P3DOS0 ( n1 n2 n3 n4 id -- n5 n6 n7 n8 f )
    $C5 C,                      \ push bc            ; IP
    $D5 C,                      \ push de            ; RP
    $DD C, $E5 C,               \ push ix
\ Interrupts stay off from here until SP is BASIC's: below, SP climbs
\ over the three registers just saved, and an interrupt taken there
\ would push its return address on them. An ei stood here until
\ 2026-12-26 (found by reading the code, never seen to fail).
    (STREAM-MMU7,)              \ di, A = heap page
    $08 C,                      \ ex af, af'         ; kept in A'
    $ED C, $73 C, $2C +ORIGIN , \ ld (SP_Saved), sp
    $21 C, 6 ,                  \ ld hl, 6
    $39 C,                      \ add hl, sp
    $F9 C,                      \ ld sp, hl          ; on id
    $D1 C,                      \ pop de             ; DE = id
    $E1 C,                      \ pop hl             ; L = n4
    $D9 C,                      \ exx
    $C1 C, $D1 C, $E1 C,        \ pop bc de hl       ; n3 n2 n1
    $D9 C,                      \ exx                ; in B'C' D'E' H'L'
    (STREAM-BASIC,)
    $ED C, $7B C, 8 +ORIGIN ,   \ ld sp, (SP_Basic)
    $FB C,                      \ ei
    $08 C,                      \ ex af, af'
    $F5 C,                      \ push af            ; heap page
    $7D C,                      \ ld a, l            ; A = n4
    $0E C, 0 C,                 \ ld c, 0            ; RAM bank 0
    $F3 C, $CF C, $94 C, $FB C, \ di rst 8 db $94 ei ; M_P3DOS
    $08 C,                      \ ex af, af'         ; result in A'
    $F1 C,                      \ pop af             ; heap page
    (STREAM-FORTH,)
    $ED C, $7B C, $2C +ORIGIN , \ ld sp, (SP_Saved)
    $FB C,                      \ ei
    $DD C, $E1 C,               \ pop ix
    $D1 C,                      \ pop de             ; RP
    $C1 C,                      \ pop bc             ; IP
    $21 C, 10 ,                 \ ld hl, 10
    $39 C,                      \ add hl, sp
    $F9 C,                      \ ld sp, hl          ; drop 5 cells
    $D9 C,                      \ exx
    $E5 C, $D5 C, $C5 C,        \ push hl de bc      ; n5 n6 n7
    $D9 C,                      \ exx
    $08 C,                      \ ex af, af'         ; result A, Fc
    $6F C,                      \ ld l, a
    $26 C, 0 C,                 \ ld h, 0
    $E5 C,                      \ push hl            ; n8
    $21 C, 0 ,                  \ ld hl, 0
    $3F C,                      \ ccf
    $CB C, $15 C,               \ rl l               ; 1 if Fc was 0
    $E5 C,                      \ push hl            ; f
    $DD C, $E9 C,               \ jp (ix)
    SMUDGE

\ INKEY# pieces that differ: the error trap
\ DOES: push ERR_SP and the handler, point ERR_SP there
\ DOT:  register the handler with M_ERRH
: (STREAM-TRAP,) ( -- a )       \ a: where the handler address goes
    STREAM-DOT? IF
        $21 C, HERE 0 ,         \ ld hl, handler
        $CF C, $95 C,           \ rst 8 db $95       ; M_ERRH
    ELSE
        $2A C, $5C3D ,          \ ld hl, (ERR_SP)
        $E5 C,                  \ push hl
        $21 C, HERE 0 ,         \ ld hl, handler
        $E5 C,                  \ push hl
        $ED C, $73 C, $5C3D ,   \ ld (ERR_SP), sp
    THEN ;

: (STREAM-UNTRAP,) ( -- )
    STREAM-DOT? IF
        $E5 C, $D5 C,           \ push hl de         ; c ior
        $21 C, 0 ,              \ ld hl, 0
        $CF C, $95 C,           \ rst 8 db $95       ; M_ERRH off
        $D1 C, $E1 C,           \ pop de hl
    ELSE
        $C1 C, $C1 C,           \ pop bc bc          ; handler, old
        $ED C, $43 C, $5C3D ,   \ ld (ERR_SP), bc
    THEN ;

\ entered on a BASIC error: leaves A = ERR_NR, SP on the saved channel
: (STREAM-HANDLER,) ( -- )
    (STREAM-BASIC,)             \ +3DOS may have left another bank
    STREAM-DOT? IF              \ A = report code - 1, SP unknown
        $2A C, 8 +ORIGIN ,      \ ld hl, (SP_Basic)
        $01 C, -4 ,             \ ld bc, -4
        $09 C,                  \ add hl, bc
        $F9 C,                  \ ld sp, hl          ; on the channel
        $FB C,                  \ ei
        $5F C,                  \ ld e, a
        $D5 C,                  \ push de
        $21 C, 0 ,              \ ld hl, 0
        $CF C, $95 C,           \ rst 8 db $95       ; M_ERRH off
        $D1 C,                  \ pop de
        $7B C,                  \ ld a, e
    ELSE                        \ SP on the old ERR_SP
        $FB C,                  \ ei
        $C1 C,                  \ pop bc
        $ED C, $43 C, $5C3D ,   \ ld (ERR_SP), bc
        $3A C, $5C3A ,          \ ld a, (ERR_NR)
    THEN ;

\ (INKEY#) ( s -- c ior )
\ c is the byte when ior is 0; c is 0 when ior is -1 (no byte for now)
\ or the ERR_NR of the report the ROM raised (e.g. 18 at end of file).
CODE (INKEY#) ( s -- c ior )
    $E1 C,                      \ pop hl             ; L = stream
    $C5 C,                      \ push bc            ; IP
    $D5 C,                      \ push de            ; RP
    $DD C, $E5 C,               \ push ix
    (STREAM-MMU7,)              \ A = heap page
    $ED C, $73 C, $2C +ORIGIN , \ ld (SP_Saved), sp
    0 $56 (STREAM-NR,)          \ nextreg $56, 0
    1 $57 (STREAM-NR,)          \ nextreg $57, 1
    $ED C, $7B C, 8 +ORIGIN ,   \ ld sp, (SP_Basic)
    $FB C,                      \ ei
    $F5 C,                      \ push af            ; heap page
    $ED C, $5B C, $5C51 ,       \ ld de, (CURCHL)
    $D5 C,                      \ push de            ; channel now
    $7D C,                      \ ld a, l
    $08 C,                      \ ex af, af'         ; rst 8 keeps A'
    (STREAM-TRAP,)              \ ( a )   before the select: a stream
    $08 C,                      \ ex af, af'         ; not open is a
    $1601 (STREAM-ROM,)         \ select stream s    ; report too
    $15E6 (STREAM-ROM,)         \ INPUT-AD: Fc=1 A = byte
    $6F C,                      \ ld l, a
    $26 C, 0 C,                 \ ld h, 0            ; HL = c
    $11 C, 0 ,                  \ ld de, 0           ; DE = ior
    $38 C, 2 C,                 \ jr c, +2
    $6A C,                      \ ld l, d            ; no byte: c = 0
    $1B C,                      \ dec de             ; ior = -1
    (STREAM-UNTRAP,)
    $18 C, HERE 0 C,            \ jr common          ( a b )
    SWAP HERE SWAP !            \ handler:           ( b )
    (STREAM-HANDLER,)
    $FD C, $36 C, 0 C, $FF C,   \ ld (iy+0), $FF     ; ERR_NR = OK
    $5F C,                      \ ld e, a
    $16 C, 0 C,                 \ ld d, 0            ; DE = ior
    $21 C, 0 ,                  \ ld hl, 0           ; HL = c
    HERE OVER 1+ - SWAP C!      \ common:            ( )
    $C1 C,                      \ pop bc             ; channel saved
    $E5 C, $D5 C,               \ push hl de
    $60 C, $69 C,               \ ld h, b  ld l, c
    $1615 (STREAM-ROM,)         \ CHAN-FLAG: channel back
    $D1 C, $E1 C,               \ pop de hl
    $D9 C,                      \ exx                ; c ior in alt.
    $F1 C,                      \ pop af             ; heap page
    (STREAM-FORTH,)
    $ED C, $7B C, $2C +ORIGIN , \ ld sp, (SP_Saved)
    $FB C,                      \ ei
    $DD C, $E1 C,               \ pop ix
    $D1 C,                      \ pop de             ; RP
    $C1 C,                      \ pop bc             ; IP
    $D9 C,                      \ exx
    $E5 C, $D5 C,               \ push hl de         ; c ior
    $D9 C,                      \ exx
    $DD C, $E9 C,               \ jp (ix)
    SMUDGE

\ INKEY# ( s -- c ior )
\ Streams 0 and 1 are the keyboard (channel K). Selecting K clears the
\ "new key" bit of FLAGS (CHAN-K in the ROM), so (INKEY#) would hardly
\ ever see a key there (found on MAME, 2026-12-12): they go to INKEY,
\ decoded as KEY does.
: INKEY# ( s -- c ior )
    DUP 2 U< IF
        DROP INKEY ?DUP IF  0  ELSE  0 -1  THEN
    ELSE
        (INKEY#)
    THEN ;

\ P3DOS0 results -> ior: 0, or the error code left in A
: (STREAM-IOR) ( n5 n6 n7 n8 f -- ior )
    IF  >R 2DROP DROP R>  ELSE  2DROP 2DROP 0  THEN ;

\ Opening or closing a stream moves BASIC's memory up to STKEND. In
\ the DOT, $8000 and up holds vForth's page $28 instead of BASIC's
\ bank 2: refuse (ior 3, "4 Out of memory") when BASIC reaches there.
: (STREAM-ROOM?) ( -- f )
    STREAM-DOT? IF  $5C65 @ $7F00 U<  ELSE  -1  THEN ;

\ IDE_STREAM_OPEN: A = stream, DE = string, BC = its length.
\ The string is copied to PAD: S" leaves it in the heap ($E000 and
\ up), where page 1 is during the call (found on MAME, 2026-12-12).
: OPEN# ( a n s -- ior )
    (STREAM-ROOM?) IF
        >R TUCK PAD SWAP CMOVE  \ n          string now at PAD
        0 PAD ROT R>            \ 0 pad n s
        $0056 P3DOS0 (STREAM-IOR)
    ELSE
        DROP 2DROP 3
    THEN ;

\ IDE_STREAM_CLOSE: A = stream; streams 0-3 get their default back
: CLOSE# ( s -- ior )
    (STREAM-ROOM?) IF
        >R 0 0 0 R>
        $0059 P3DOS0 (STREAM-IOR)
    ELSE
        DROP 3
    THEN ;

: STREAM ;                      \ what NEEDS STREAM looks for
