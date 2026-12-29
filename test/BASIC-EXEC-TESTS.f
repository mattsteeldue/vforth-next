\
\ BASIC-EXEC-TESTS.f
\
\ Tests for lib/BASIC-EXEC.f: BASIC-EXEC and the words behind BASIC".
\
\ Needs the real NextZXOS: run it on CSpect, MAME or the Next, not on
\ the headless emulator (it cannot run BASIC). DOES and DOT alike:
\ where a line holds a dot-command the DOT must refuse it, see BX-DOT.
\ In .vforth, once before the INCLUDE, type at the prompt
\     NEEDS BASIC-EXEC
\     BASIC" BORDER 9"
\ since there the first error of a session closes every open file, this
\ one too ("F_GETLINE pos error"): see (BX-BLOCKS) in the module.
\ Passed on MAME, DOES and DOT, 2026-12-24.
\ The dot-command .mdv has a file of its own, BASIC-EXEC-MDV-TESTS.f,
\ because it needs mdr.drv and does not run in the DOT.
\
\ Leaves the BASIC variable bxz behind. The lines print something here
\ and there: only the "Incorrect result" kind of message is a failure.
\
\ BASIC" is not run here: on any error it ends in QUIT, which would
\ stop this file. By hand, and what must come out:
\   BASIC" BORDER 9"      K? NextBASIC report.
\   BASIC" PROC zz()"     98? NextBASIC report.
\   BASIC" .nosuchdot"    Dot-command error.   (DOT: No dot-commands...)
\

NEEDS BASIC-EXEC
NEEDS S"

MARKER TESTING-TASK

NEEDS TESTING

DECIMAL                         \ lib/testing.f leaves BASE in HEX

\ what every call must put back: the pages on MMU4-MMU7, and T_ADDR,
\ where BASIC keeps its place in the line that started vForth
$54 REG@ CONSTANT BX-MMU4
$55 REG@ CONSTANT BX-MMU5
$56 REG@ CONSTANT BX-MMU6
$57 REG@ CONSTANT BX-MMU7
$5C74 @  CONSTANT BX-TADDR
$5C48 C@ CONSTANT BX-BORDCR

\ the border BASIC believes in: BORDCR, since on LAYER 1,2 the screen
\ does not show it (the border there follows PAPER)
: BX-BORDER ( -- n )  $5C48 C@ 8 / 7 AND ;

\ the ior expected of a line with a dot-command: n, or -2 in the DOT
: BX-DOT ( n -- n | -2 )  STREAM-DOT? IF DROP -2 THEN ;

\ a block not read yet: after an error the DOT used to lose the block
\ file (2026-12-24). The number moves on, or a buffer would answer
200 VARIABLE BX-BLK  200 BX-BLK !
: BX-FRESH ( -- f )
    BX-BLK @ BLOCK 0=  2 BX-BLK +! ;

\ the lines, compiled: S" keeps them in the heap
: L-OK      S" PRINT 1+2" BASIC-EXEC ;
: L-BORDER  S" BORDER 4" BASIC-EXEC ;
: L-LET     S" LET bxz=5" BASIC-EXEC ;
: L-VAR     S" IF bxz=5 THEN BORDER 9" BASIC-EXEC ;
: L-NOVAR   S" PRINT nosuchvar" BASIC-EXEC ;
: L-COLOUR  S" BORDER 9" BASIC-EXEC ;
: L-DIV     S" PRINT 1/0" BASIC-EXEC ;
: L-SYNTAX  S" BORDER +" BASIC-EXEC ;
: L-PROC    S" PROC zz()" BASIC-EXEC ;
: L-MANY    S" BORDER 1: BORDER 9: BORDER 2" BASIC-EXEC ;
: L-POINT   S" PRINT .5+2.25" BASIC-EXEC ;
: L-DATE    S" .date" BASIC-EXEC ;
: L-AFTER   S" BORDER 3: .date: BORDER 5" BASIC-EXEC ;
: L-NODOT   S" .nosuchdot" BASIC-EXEC ;

TESTING \ lines that work

T{ L-OK -> 0 }T
T{ L-BORDER -> 0 }T
T{ BX-BORDER -> 4 }T
T{ L-LET -> 0 }T
T{ L-VAR -> 20 }T               \ 20: so bxz is 5, and THEN was run
T{ L-POINT -> 0 }T              \ .5 is no dot-command

TESTING \ reports: a code, never BASIC

T{ L-COLOUR -> 20 }T            \ "K Invalid colour"
T{ BX-FRESH -> 0 }T
T{ L-DIV -> 6 }T                \ "6 Number too big"
T{ BX-FRESH -> 0 }T
T{ L-NOVAR -> 2 }T              \ "2 Variable not found"
T{ L-SYNTAX -> 12 }T            \ "C Nonsense in BASIC"
T{ BX-FRESH -> 0 }T
T{ L-PROC -> 98 }T              \ "No DEFPROC", no letter
T{ L-MANY -> 20 }T
T{ BX-BORDER -> 1 }T            \ the line stopped at the error

TESTING \ dot-commands: run in DOES, refused in the DOT

T{ L-DATE -> 0 BX-DOT }T
T{ L-NODOT -> 255 BX-DOT }T
T{ BX-FRESH -> 0 }T
T{ L-BORDER L-AFTER -> 0 0 BX-DOT }T
\ 5: BASIC went on after the dot. 4 in the DOT: nothing was run
T{ BX-BORDER -> STREAM-DOT? 5 + }T

TESTING \ (BX-DOT?): is there a dot-command?

\ | stands for a quote, which S" cannot hold
CREATE BX-TXT 64 ALLOT
: BX-Q ( a n -- a n )
    >R BX-TXT R@ CMOVE
    BX-TXT R@ + BX-TXT DO
        I C@ [CHAR] | = IF  [CHAR] " I C!  THEN
    LOOP  BX-TXT R> ;

: Q1  S" .mdv" (BX-DOT?) 0= ;
: Q2  S"   .mdv" (BX-DOT?) 0= ;
: Q3  S" PRINT 1:.48k" (BX-DOT?) 0= ;
: Q4  S" IF a THEN .mdv x" (BX-DOT?) 0= ;
: Q5  S" PRINT |a|: .b" BX-Q (BX-DOT?) 0= ;
: Q6  S" PRINT .5" (BX-DOT?) 0= ;
: Q7  S" PRINT 5.+1" (BX-DOT?) 0= ;
: Q8  S" PRINT |a: .b|;.5" BX-Q (BX-DOT?) 0= ;

T{ Q1 Q2 Q3 Q4 Q5 -> 0 0 0 0 0 }T
T{ Q6 0= Q7 0= Q8 0= -> 0 0 0 }T
T{ PAD 0 (BX-DOT?) -> 0 }T

TESTING \ (BX-CODE): the report as text

: C0   0 (BX-CODE) S" 0" COMPARE ;
: C10  10 (BX-CODE) S" A" COMPARE ;
: C27  27 (BX-CODE) S" R" COMPARE ;
: C28  28 (BX-CODE) S" 28" COMPARE ;    \ no letter in the manual
: C29  29 (BX-CODE) S" a" COMPARE ;
: C43  43 (BX-CODE) S" o" COMPARE ;
: C98  98 (BX-CODE) S" 98" COMPARE ;
\ still decimal digits with BASE in HEX, and BASE is left alone
: CHEX  HEX  98 (BX-CODE) S" 98" COMPARE  BASE @  DECIMAL ;

T{ C0 C10 C27 -> 0 0 0 }T
T{ C28 C29 C43 C98 -> 0 0 0 0 }T
T{ CHEX -> 0 16 }T

TESTING \ everything put back

T{ $54 REG@ -> BX-MMU4 }T
T{ $55 REG@ -> BX-MMU5 }T
T{ $56 REG@ -> BX-MMU6 }T
T{ $57 REG@ -> BX-MMU7 }T
T{ $5C74 @ -> BX-TADDR }T
T{ $5C3A C@ -> 255 }T           \ ERR_NR: BASIC must find "OK"

BX-BORDCR $5C48 C!

CR .( BASIC-EXEC-TESTS done ) CR

