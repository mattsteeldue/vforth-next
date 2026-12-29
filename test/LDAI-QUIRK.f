\
\ LDAI-QUIRK.f
\
\ Does the Z80N have the NMOS fault of LD A,I ?  A hardware probe.
\
\ LD A,I copies IFF2 into P/V. On an NMOS Zilog chip, when an interrupt
\ is accepted right after LD A,I, P/V reads 0 although interrupts are
\ enabled (CMOS chips fixed it). The book in doc/ says the Z80N copies
\ IFF2 correctly; planners/NEXTREG-ATOMIC-PLAN.md waits for this test.
\
\ The loop is 45 T-states, 9 of them LD A,I: about one interrupt in
\ five lands right after it. With interrupts on, an NMOS chip shows
\ P/V = 0 about once every five frames; a chip without the fault never.
\
\ Run on the real Next (an emulator only shows its own Z80 model):
\
\   INCLUDE TEST/LDAI-QUIRK.F
\   100 0 LDAI-TEST      \ interrupts on : P/V = 0 should stay 0
\   10 1 LDAI-TEST       \ control, DI   : P/V = 0 on every LD A,I
\
\ The control proves the counter works: 10 x 60000 = 600000 and
\ frames 0, since FRAMES stops under DI.
\
.( LDAI-QUIRK )
\
CODE LDAI-COUNT  ( u f -- n )  \ u times LD A,I; n = times P/V was 0
    $D9 C,              \ exx
    $E1 C,              \ pop hl          f: true = run under DI
    $7C C,              \ ld a,h
    $B5 C,              \ or l
    $C1 C,              \ pop bc          u (0 = 65536)
    $21 C, 0 ,          \ ld hl,0         n
    $28 C, 1 C,         \ jr z,+1
    $F3 C,              \ di
    HERE                \ A:
    $ED C, $57 C,       \ ld a,i          P/V = IFF2
    $E2 C, DUP 15 + ,   \ jp po,A+15
    $0B C,              \ dec bc          A+5
    $78 C,              \ ld a,b
    $B1 C,              \ or c
    $20 C, $F6 C,       \ jr nz,A
    $FB C,              \ ei
    $E5 C,              \ push hl
    $D9 C,              \ exx
    $DD C, $E9 C,       \ jp (ix)
    $23 C,              \ inc hl          A+15
    $C3 C, 5 + ,        \ jp A+5
    SMUDGE
\
: LDAI-TEST  ( k f -- )  \ k runs of 60000 LD A,I
    23672 @ >R          \ FRAMES, low cell
    SWAP 0 0 ROT 0 DO   \ ( f d )
        60000 3 PICK LDAI-COUNT 0 D+
    LOOP
    ROT DROP
    CR ." P/V = 0 : " D.
    CR ." frames  : " 23672 @ R> - U.
    CR
;
