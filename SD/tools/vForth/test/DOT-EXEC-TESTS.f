\
\ DOT-EXEC-TESTS.f
\
\ Tests for lib/DOT-EXEC.f. DOES only: in .vforth no dot-command can
\ run, and this file stops at once with message #70.
\ Needs the real NextZXOS (CSpect, MAME, the Next), not the headless
\ emulator. The dot-commands tried first are made here, a few bytes of
\ Z80 each, in c:/dxtest.dot, deleted at the end; then .date, .ls and
\ .mem from c:/dot. Passed on MAME, 2026-12-25.
\

NEEDS DOT-EXEC
STREAM-DOT? 70 ?ERROR

NEEDS S"
NEEDS F_UNLINK

MARKER TESTING-TASK

NEEDS TESTING

DECIMAL                         \ lib/testing.f leaves BASE in HEX

$54 REG@ CONSTANT DT-MMU4
$55 REG@ CONSTANT DT-MMU5
$56 REG@ CONSTANT DT-MMU6
$57 REG@ CONSTANT DT-MMU7
$5C74 @  CONSTANT DT-TADDR      \ T_ADDR, see lib/BASIC-EXEC.f
$5C3D @  CONSTANT DT-ERRSP      \ ERR_SP, where the trap goes
DT-ERRSP @ CONSTANT DT-ONERR    \ NextZXOS's error routine, $5B3A,
DT-ONERR @ CONSTANT DT-CODE     \ and how it begins

\ a dot-command is plain Z80 code at $2000; it ends with RET, Fc=0 good,
\ Fc=1 failed: A = esxDOS code, or A=0 and HL = its message, whose last
\ character has bit 7 set. Each one here: length, bytes.
CREATE D-GOOD  2 C,
    $A7 C,                      \ and a              ; Fc=0
    $C9 C,                      \ ret
CREATE D-CODE  4 C,
    $3E C, 5 C,                 \ ld a, 5            ; esx_enoent
    $37 C,                      \ scf
    $C9 C,                      \ ret
CREATE D-OWN   8 C,
    $21 C, $2006 ,              \ ld hl, $2006       ; the message
    $AF C,                      \ xor a
    $37 C,                      \ scf
    $C9 C,                      \ ret
    CHAR H C,  CHAR i $80 + C,  \ $2006: "Hi"
\ INK 99 is a report raised by the ROM: it does not come back here, but
\ goes where ERR_SP says. Without the trap it would end in BASIC.
CREATE D-REPORT  8 C,
    $3E C, 16 C,                \ ld a, 16           ; INK
    $D7 C,                      \ rst $10
    $3E C, 99 C,                \ ld a, 99
    $D7 C,                      \ rst $10            ; K Invalid colour
    $A7 C,                      \ and a
    $C9 C,                      \ ret
CREATE D-TADDR  8 C,
    $21 C, 0 ,                  \ ld hl, 0
    $22 C, $5C74 ,              \ ld (T_ADDR), hl
    $A7 C,                      \ and a
    $C9 C,                      \ ret
\ HL on entry is the rest of the command line: copy its first letter to
\ DT-CHAR (not to $5B00: no free buffer there, but paging routines)
0 VARIABLE DT-CHAR  0 DT-CHAR !
CREATE D-TAIL  6 C,
    $7E C,                      \ ld a, (hl)
    $32 C, DT-CHAR ,            \ ld (DT-CHAR), a
    $A7 C,                      \ and a
    $C9 C,                      \ ret

\ M_DOSVERSION: Fz=1 in "NextZXOS mode". An error trap in the way made
\ NextZXOS answer "48K mode" (2026-12-25), and .mem refused to work
CREATE D-MODE  8 C,
    $CF C, $88 C,               \ rst 8 db $88       ; M_DOSVERSION
    $C8 C,                      \ ret z              ; Fc=0 too
    $3E C, 1 C,                 \ ld a, 1
    $37 C,                      \ scf
    $C9 C,                      \ ret
    0 C,

CREATE DT-FILE ," c:/dxtest.dot" 0 C,
0 VARIABLE DT-FH  0 DT-FH !

\ write one of the above to the file; mode $0E: write, create, truncate
: DT-MAKE ( a -- )
    DT-FILE 1+ PAD $0E F_OPEN 41 ?ERROR  DT-FH !
    COUNT DT-FH @ F_WRITE 47 ?ERROR  DROP
    DT-FH @ F_CLOSE DROP ;

\ no drive in the path: ":" ends a command line
: DT-RUN ( a -- ior )
    DT-MAKE  S" /dxtest.dot x" DOT-EXEC ;

: DT-SAME ( a n -- f )          \ 0 if it is the last message
    DOT-ERROR COMPARE ;

: M-NONE  DOT-ERROR NIP ;
: M-HI    S" Hi" DT-SAME ;
: M-FILE  S" No such file or dir" DT-SAME ;
: M-CMD   S" No such command" DT-SAME ;
: L-NODOT S" nosuchdot" DOT-EXEC ;
: L-DATE  S" date" DOT-EXEC ;
: L-LS    S" ls /dxtest.dot" DOT-EXEC ;     \ calls M_P3DOS
: L-MEM   S" mem" DOT-EXEC ;                \ this one too

TESTING \ how a dot-command ends

T{ D-GOOD DT-RUN -> 0 }T
T{ M-NONE -> 0 }T
T{ D-CODE DT-RUN -> 5 }T
T{ M-FILE -> 0 }T
T{ D-OWN DT-RUN -> 255 }T
T{ M-HI -> 0 }T
T{ D-REPORT DT-RUN -> 276 }T    \ 256 + 20, "K Invalid colour"
T{ M-NONE -> 0 }T
T{ $5C3A C@ -> 255 }T           \ ERR_NR: BASIC must find "OK"
T{ D-GOOD DT-RUN -> 0 }T        \ and all is well after a report
T{ L-NODOT -> 22 }T
T{ M-CMD -> 0 }T

TESTING \ the command line

T{ D-TAIL DT-RUN -> 0 }T
T{ DT-CHAR C@ -> 120 }T         \ x

TESTING \ dot-commands of the system

T{ L-DATE -> 0 }T
T{ L-LS -> 0 }T
T{ L-MEM -> 0 }T
T{ D-MODE DT-RUN -> 0 }T

TESTING \ everything put back

T{ D-TADDR DT-RUN -> 0 }T
T{ $5C74 @ -> DT-TADDR }T
T{ $5C3D @ -> DT-ERRSP }T
T{ DT-ONERR @ -> DT-CODE }T     \ the trap's jp is gone
T{ $54 REG@ -> DT-MMU4 }T
T{ $55 REG@ -> DT-MMU5 }T
T{ $56 REG@ -> DT-MMU6 }T
T{ $57 REG@ -> DT-MMU7 }T
T{ 300 BLOCK 0= -> 0 }T
T{ DT-FILE 1+ F_UNLINK -> 0 }T

CR .( DOT-EXEC-TESTS done ) CR

