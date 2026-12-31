\
\ system-relocate.f
\
.( SYSTEM-RELOCATE )
\
\ SYSTEM-RELOCATE ( a -- )
\ While vForth runs, move everything that lives from the Calculator
\ Stack up to LIMIT, so that LIMIT becomes a. The dictionary and the
\ stack go on sharing one free zone, in one piece, and what is left
\ between a and $E000 is free for other uses: $C000 empties MMU6.
\
\           at COLD         $C000 SYSTEM-RELOCATE
\   S0 TIB  $D0F4           $B0F4   Calculator Stack below, TIB above
\   R0      $D194           $B194   Return Stack below, user variables
\   FIRST   $D1E4           $B1E4   seven block buffers
\   LIMIT   $E000           $C000
\
\ The idea is the author's, from the 48K/128K version: Screens 220-223,
\ MOVE-SP MOVE-RP MOVE-LIMIT. They moved one area at a time and emptied
\ the buffers. Here one copy in machine code moves all of it, buffers
\ included, so nothing is lost and it works in the middle of an INCLUDE
\ or a LOAD too (their text is in a buffer, that WORD looks up again
\ through BLOCK every time).
\
\ Errors: #2  Dictionary full: less than 512 bytes would be left.
\         #17 Can't be executed: a is over $E000, or over $C000 while
\             MMU6 does not hold vForth's own page.
\         #18 Can't be compiled: lib/OVERLAY.f is loaded.
\
\ An address in the area kept by a program is not corrected. In the core
\ there is one, the SP kept by CATCH: do not move between a CATCH and
\ its THROW.
\ Plan and tests on MAME: planners/OVERLAY-PLAN.md.
\

\ While OVERLAY is there the system must stay where it is: the inner
\ interpreter of the overlays is just above LIMIT, and the window is
\ theirs. NO-OVERLAY first. -FIND leaves xt b tf, or a lone 0: the flag
\ ?ERROR wants. OVERLAY.f loads this file too, but before OVERLAY is
\ defined.
-FIND OVERLAY  $12 ?ERROR       \ $12 = 18: BASE may be HEX here

BASE @ DECIMAL

\ Copy from SP up to limit, delta bytes away, and go on there. Both
\ stack pointers and USER_Pointer, the cell of the origin every user
\ variable is reached through, change here, in one step: an interrupt or
\ a Forth word in between would see half a system.
\ delta is kept in BC', and nothing is pushed from the copy until SP is
\ the new one: the two areas may overlap, and a push on the old stack
\ would then land on what has just been copied.
CODE (SYSTEM-MOVE) ( delta limit -- )
    $F3 C,                      \ di
    $E1 C,                      \ pop hl            ; HL = limit
    $D9 C, $C1 C, $D9 C,        \ exx pop bc exx    ; BC' = delta
    $C5 C,                      \ push bc           ; IP
    $D5 C,                      \ push de           ; RP
    $EB C,                      \ ex de, hl         ; DE = limit
    $21 C, 0 ,                  \ ld hl, 0
    $39 C,                      \ add hl, sp        ; HL = SP, the start
    $EB C,                      \ ex de, hl         ; HL = limit, DE = SP
    $B7 C,                      \ or a              ; Fc = 0
    $ED C, $52 C,               \ sbc hl, de
    $44 C, $4D C,               \ ld b, h ld c, l   ; BC = length
    $D9 C, $C5 C, $D9 C,        \ exx push bc exx
    $E1 C,                      \ pop hl            ; HL = delta
    $CB C, $7C C,               \ bit 7, h
    $28 C, 6 C,                 \ jr z, up
    $19 C,                      \ add hl, de        ; down: from the start
    $EB C,                      \ ex de, hl         ; HL = from, DE = to
    $ED C, $B0 C,               \ ldir
    $18 C, 10 C,                \ jr done
    $19 C,                      \ add hl, de        ; up: from the end
    $EB C,                      \ ex de, hl
    $09 C, $2B C,               \ add hl, bc dec hl ; last byte, from
    $EB C,                      \ ex de, hl
    $09 C, $2B C,               \ add hl, bc dec hl ; last byte, to
    $EB C,                      \ ex de, hl
    $ED C, $B8 C,               \ lddr
    $D9 C,                      \ exx               ; done:
    $21 C, 0 ,                  \ ld hl, 0
    $39 C,                      \ add hl, sp
    $09 C,                      \ add hl, bc        ; + delta
    $F9 C,                      \ ld sp, hl         ; on the copy, now
    $C5 C,                      \ push bc
    $D9 C,                      \ exx
    $E1 C,                      \ pop hl            ; HL = delta
    $D1 C,                      \ pop de            ; the old RP
    $EB C,                      \ ex de, hl         ; DE = delta
    $19 C,                      \ add hl, de        ; HL = the new RP
    $E5 C,                      \ push hl
    $2A C, $2E +ORIGIN ,        \ ld hl, (USER_Pointer)
    $19 C,                      \ add hl, de
    $22 C, $2E +ORIGIN ,        \ ld (USER_Pointer), hl
    $D1 C,                      \ pop de            ; RP
    $C1 C,                      \ pop bc            ; IP
\ lib/OVERLAY.f keeps an inner interpreter of its own just above LIMIT,
\ and an error or a MARKER may have left IX there. This move is what may
\ give that memory another use: from here on IX is the core's again.
    $DD C, $21 C, (NEXT) ,      \ ld ix, (NEXT)
    $FB C,                      \ ei
    $DD C, $E9 C,               \ jp (ix)           ; next
    SMUDGE

\ The page vForth has on MMU6: 0, or $2A in the dot-command, the variant
\ whose ORIGIN is $2000.
0 +ORIGIN $2000 = $2A AND CONSTANT (SYSTEM-PAGE)

\ After the copy the pointers into the area are corrected, in the new
\ copy of the user variables; USED and PREV are addresses of buffers.
\ The cells of the origin are the values COLD starts again from: so COLD
\ leaves the system where it is.
: SYSTEM-RELOCATE ( a -- )
    $E000 OVER U< 17 ?ERROR
    $C000 OVER U< IF  $56 REG@ (SYSTEM-PAGE) - 17 ?ERROR  THEN
    HERE 512 +  LIMIT @ S0 @ - +  OVER U< 0= 2 ?ERROR
    LIMIT @ -                           \ delta
    DUP IF
        DUP LIMIT @ (SYSTEM-MOVE)
        DUP S0    +!  DUP R0    +!  DUP TIB  +!
        DUP FIRST +!  DUP LIMIT +!
        DUP USED  +!  DUP PREV  +!
        DUP $12 +ORIGIN +!  DUP $14 +ORIGIN +!  DUP $16 +ORIGIN +!
        DUP $22 +ORIGIN +!  DUP $24 +ORIGIN +!
    THEN
    DROP ;

BASE !
