\
\ DOT-EXEC.f
\
.( DOT-EXEC )
\
\ Run a NextZXOS dot-command from vForth (DOES variant only):
\
\   DOT-EXEC   ( a n -- ior )  run the command line a n
\   DOT-ERROR  ( -- a n )      the message of the last one that failed
\   DOT"       ( -- )          run the text up to the next "
\
\     DOT" mem"
\     S" mdv insert /X.MDR" DOT-EXEC .
\
\ The text is what follows the dot in BASIC, WITHOUT the dot: here one
\ would be part of the name, as in "./my.dot", a file of the current
\ directory. A plain name is looked for in c:/dot.
\
\ ior: 0 OK; 1-31 an error code of esxDOS (5 "No such file or dir");
\ 255 the dot-command gave a message of its own; 256 + n: it stopped
\ with report n of BASIC, numbered as in lib/BASIC-EXEC.f (276 is 20,
\ "K Invalid colour"); 260, "4 Out of memory", also when the text does
\ not fit in memory; -2 in .vforth, where nothing is run.
\ For 1-255 DOT-ERROR is the text of the message, else it is empty.
\ DOT" stops with ?ERROR on any ior but 0:
\   #71 Dot-command error.          (after the message, ior 1-255)
\   #68 NextBASIC report.           (after the number, ior 256 + n)
\   #70 No dot-commands in .vforth. (ior -2)
\
\ BASIC-EXEC (lib/BASIC-EXEC.f) runs dot-commands too, but it is inside
\ the NextZXOS call M_P3DOS all the time, and a dot-command that makes
\ that call itself (.install, .mem) resets the machine. M_EXECCMD, used
\ here, is a call of the esxDOS kind: nothing is nested.
\ Plan and tests on MAME: planners/DOT-EXEC-PLAN.md.
\

NEEDS STREAM
NEEDS PARSE
NEEDS H"
NEEDS (H")

MARKER NO-DOT-EXEC

\ resolve a forward "jr" whose offset byte is at a: jump to HERE
: (DX-JR) ( a -- )
    HERE OVER 1+ - SWAP C! ;

\ the last message, a counted string: M_GETERR writes at most 32 bytes
\ after the count
CREATE DX-MSG 33 ALLOT

\ The trap for BASIC errors. A BASIC error that the dot-command does
\ not catch jumps to the address in the cell ERR_SP points at, and would
\ leave vForth. The usual trap, our address in that cell (INKEY# in
\ lib/STREAM.f), is seen by NextZXOS: M_DOSVERSION says "NextZXOS mode"
\ only if the cell holds $5B3A, its own error routine in RAM, or else
\ "48K mode", and .mem refused to work (found tracing it on MAME,
\ 2026-12-25). So the cell keeps that address, and it is the routine
\ there that begins, during the call only, with a jp to our handler.
CREATE DX-JP  $C3 C, 0 ,        \ jp handler; the address is set below
CREATE DX-AT  0 ,               \ where it goes: what the cell held

\ exchange the three bytes at DX-JP with those at (DX-AT): once to set
\ the trap, once more to put NextZXOS's bytes back. Uses AF BC DE HL.
: (DX-SWAP,) ( -- )
    $ED C, $5B C, DX-AT ,       \ ld de, (DX-AT)
    $21 C, DX-JP ,              \ ld hl, DX-JP
    $06 C, 3 C,                 \ ld b, 3
    $4E C,                      \ ld c, (hl)        ; loop:
    $1A C,                      \ ld a, (de)
    $77 C,                      \ ld (hl), a
    $79 C,                      \ ld a, c
    $12 C,                      \ ld (de), a
    $23 C,                      \ inc hl
    $13 C,                      \ inc de
    $10 C, $F7 C, ;             \ djnz loop

\ (DOT-EXEC) ( a buf -- ior )
\ a: the command line, closed by $00; buf: 32 bytes for the message.
\ Both below $E000: during the call MMU7 holds page 1, not the heap.
\ The dot-command gets what it has when BASIC runs it: BASIC's stack,
\ between STKEND and RAMTOP, where it may make room for itself (the
\ ROM's BC_SPACES), pages 0 and 1 on top, interrupts enabled.
CODE (DOT-EXEC) ( a buf -- ior )
    $C5 C,                      \ push bc            ; IP
    $D5 C,                      \ push de            ; RP
    $DD C, $E5 C,               \ push ix            ; next
\ Interrupts stay off from here until SP is BASIC's: below, SP climbs
\ over the three registers just saved, and an interrupt taken there
\ would push its return address on them.
    (STREAM-MMU7,)              \ di, A = heap page
    $ED C, $73 C, $2C +ORIGIN , \ ld (SP_Saved), sp
    $21 C, 6 ,                  \ ld hl, 6
    $39 C,                      \ add hl, sp
    $F9 C,                      \ ld sp, hl          ; on buf
    $D1 C,                      \ pop de             ; DE = buf
    $DD C, $E1 C,               \ pop ix             ; IX = a
    (STREAM-BASIC,)             \ pages 0 1 on MMU6 MMU7
    $ED C, $7B C, 8 +ORIGIN ,   \ ld sp, (SP_Basic)
    $FB C,                      \ ei
    $F5 C,                      \ push af            ; heap page
\ T_ADDR is BASIC's place in the statement that started vForth: a
\ dot-command that runs BASIC (IDE_BASIC) would move it, and leaving
\ vForth would fail. Why: (BASIC-EXEC) in lib/BASIC-EXEC.f.
    $2A C, $5C74 ,              \ ld hl, (T_ADDR)
    $E5 C,                      \ push hl
    $D5 C,                      \ push de            ; buf
\ trap on. ERR_SP moves to a cell of ours, with the same address in it:
\ the ROM sets SP there on an error, and from the old place, higher up,
\ an interrupt would spoil what BASIC and we have on the stack.
    $2A C, $5C3D ,              \ ld hl, (ERR_SP)
    $E5 C,                      \ push hl
    $5E C,                      \ ld e, (hl)
    $23 C,                      \ inc hl
    $56 C,                      \ ld d, (hl)         ; DE = $5B3A
    $D5 C,                      \ push de
    $ED C, $73 C, $5C3D ,       \ ld (ERR_SP), sp
    $ED C, $53 C, DX-AT ,       \ ld (DX-AT), de
    (DX-SWAP,)
\ M_EXECCMD ($8F): IX = command line without the dot, closed by $00
\ ($0D and ":" close it too). Out Fc=0 done; Fc=1 failed: A = esxDOS
\ code, or A = 0 and HL = the dot-command's own message, which is in
\ its memory, not ours: only M_GETERR can read it.
    $CF C, $8F C,               \ rst 8 db $8F       ; M_EXECCMD
    $FD C, $21 C, $5C3A ,       \ ld iy, $5C3A       ; as BASIC wants
    $F5 C, $E5 C,               \ push af hl         ; the answer
    (DX-SWAP,)                  \ trap off
    $E1 C, $F1 C,               \ pop hl af
\ pop and ld leave the flags alone: Fc is still the answer
    $C1 C, $C1 C,               \ pop bc bc          ; $5B3A, old
    $ED C, $43 C, $5C3D ,       \ ld (ERR_SP), bc
    $D1 C,                      \ pop de             ; buf
    $30 C, HERE 0 C,            \ jr nc, ok          ( ok )
    $F5 C,                      \ push af
    $E5 C,                      \ push hl
    $DD C, $E1 C,               \ pop ix
\ M_GETERR ($93): A = code, IX = message when A = 0; B = 1: put it
\ in the 32 bytes at DE (B = 0 would raise a BASIC report)
    $06 C, 1 C,                 \ ld b, 1
    $CF C, $93 C,               \ rst 8 db $93       ; M_GETERR
    $F1 C,                      \ pop af
    $A7 C,                      \ and a
    $20 C, 1 C,                 \ jr nz, +1
    $3D C,                      \ dec a              ; 0 -> 255
    $5F C,                      \ ld e, a
    $16 C, 0 C,                 \ ld d, 0            ; DE = ior
    $18 C, HERE 0 C,            \ jr done            ( ok d1 )
    SWAP (DX-JR)                \ ok:
    $11 C, 0 ,                  \ ld de, 0
    $18 C, HERE 0 C,            \ jr done            ( d1 d2 )
    HERE DX-JP 1+ !             \ handler:           ; SP on "old"
    (STREAM-HANDLER,)           \ ERR_SP back, A = ERR_NR
    $FD C, $21 C, $5C3A ,       \ ld iy, $5C3A
    $FD C, $36 C, 0 C, $FF C,   \ ld (iy+0), $FF     ; ERR_NR = OK
    $F5 C,                      \ push af
    (DX-SWAP,)                  \ trap off
    $F1 C,                      \ pop af
    $D1 C,                      \ pop de             ; buf, not used
    $3C C,                      \ inc a              ; report code
    $5F C,                      \ ld e, a
    $16 C, 1 C,                 \ ld d, 1            ; DE = 256 + code
    (DX-JR) (DX-JR)             \ done:
    $E1 C,                      \ pop hl
    $22 C, $5C74 ,              \ ld (T_ADDR), hl
    $F1 C,                      \ pop af             ; heap page
    (STREAM-FORTH,)             \ di, vForth's pages back
    $ED C, $7B C, $2C +ORIGIN , \ ld sp, (SP_Saved)
    $FB C,                      \ ei
    $EB C,                      \ ex de, hl          ; HL = ior
    $DD C, $E1 C,               \ pop ix
    $D1 C,                      \ pop de             ; RP
    $C1 C,                      \ pop bc             ; IP
    $F1 C,                      \ pop af             ; drop buf
    $F1 C,                      \ pop af             ; drop a
    $E5 C,                      \ push hl            ; ior
    $DD C, $E9 C,               \ jp (ix)
    SMUDGE

\ M_GETERR marks the last character with bit 7 and leaves garbage after
\ it: find it, clear the bit, set the count. 32 if there is no mark.
: (DX-COUNT) ( -- )
    32 DX-MSG C!
    DX-MSG 33 + DX-MSG 1+ DO
        I C@ $80 AND IF
            I C@ $7F AND I C!
            I DX-MSG - DX-MSG C!  LEAVE
        THEN
    LOOP ;

\ The text goes to PAD: S" leaves it in the heap, out of sight during
\ the call. It must fit below the data stack.
: DOT-EXEC ( a n -- ior )
    DX-MSG 33 ERASE
    STREAM-DOT? IF
        2DROP -2                \ .vforth is a dot-command itself: the
    ELSE                        \ other would be loaded over it
        DUP PAD + SP@ $40 - U< IF
            >R PAD R@ CMOVE
            0 PAD R> + C!       \ closed by $00
            PAD DX-MSG 1+ (DOT-EXEC)
            DUP 0 > OVER 256 < AND IF  (DX-COUNT)  THEN
        ELSE
            2DROP 260
        THEN
    THEN ;

: DOT-ERROR ( -- a n )
    DX-MSG COUNT ;

\ ?ERROR prints the counted string at HERE before the message: put the
\ dot-command's own words there, "No such command? Dot-command error."
: (DX-HERE) ( a n -- )
    DUP HERE C!  HERE 1+ SWAP CMOVE ;

\ the report number in decimal, whatever BASE is
: (DX-NUM) ( n -- a n )
    BASE @ SWAP  DECIMAL  0 <# #S #>  ROT BASE ! ;

: (DOT") ( a n -- )
    DOT-EXEC ?DUP IF
        DUP -2 = 70 ?ERROR
        DUP 256 < IF
            DROP DOT-ERROR (DX-HERE)  71
        ELSE
            256 - (DX-NUM) (DX-HERE)  68
        THEN
        1 SWAP ?ERROR
    THEN ;

\ compiled, the text is kept in the heap as S" does; interpreted,
\ PARSE leaves it where it was read (TIB or a block buffer)
: DOT" ( -- )
    STATE @ IF
        COMPILE (H")  H" ,  COMPILE (DOT")
    ELSE
        [CHAR] " PARSE (DOT")
    THEN ; IMMEDIATE
