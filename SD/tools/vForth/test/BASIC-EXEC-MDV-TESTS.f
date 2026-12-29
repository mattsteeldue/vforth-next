\
\ BASIC-EXEC-MDV-TESTS.f
\
\ Tests for lib/BASIC-EXEC.f with a dot-command that does real work:
\ .mdv, which puts a Microdrive cartridge (a .MDR file) in the driver
\ mdr.drv. The whole round without leaving vForth: insert, write a
\ file through channel M (OPEN# of lib/STREAM.f), eject, insert again,
\ read the file back.
\
\ First install the driver (it lasts until the next reset):
\     NEEDS DOT-EXEC
\     DOT" install /nextzxos/mdr.drv"
\ or .install from NextBASIC. Not with BASIC-EXEC: .install calls
\ NextZXOS (M_P3DOS) while BASIC-EXEC is
\ inside such a call already, and the machine resets (MAME, 2026-12-24;
\ .mem does the same). .mdv never makes that call.
\
\ DOES only: .vforth cannot run a dot-command, so there this file stops
\ at once with message #70.
\ Needs the real NextZXOS (CSpect, MAME, the Next), .mdv in c:/dot and
\ c:/nextzxos/mdr.drv, and vForth in c:/tools/vforth. Uses streams 4
\ and 5. Makes the cartridge c:/bxtest.mdr and deletes it at the end;
\ no other cartridge is written.
\ Passed on MAME, 2026-12-24. One already inserted is ejected first,
\ which saves its changes in its own file, as .mdv eject does.
\

NEEDS BASIC-EXEC
STREAM-DOT? 70 ?ERROR

NEEDS S"
NEEDS F_UNLINK

\ without the driver .mdv fails: stop here, with #71 "Dot-command
\ error.", before a cartridge is made
: BX-DRIVER? ( -- )  S" .mdv" BASIC-EXEC  71 ?ERROR ;
BX-DRIVER?

MARKER TESTING-TASK

DECIMAL

\ F_UNLINK wants a zero-terminated name
CREATE BX-FILE ," c:/bxtest.mdr" 0 C,
BX-FILE 1+ F_UNLINK DROP        \ left over by a run cut short

\ a new cartridge, then lib/MDR.f goes away: it is not needed any more
NEEDS MDR
MDR-NEW c:/bxtest.mdr
NO-MDR

NEEDS TESTING

DECIMAL                         \ lib/testing.f leaves BASE in HEX

$54 REG@ CONSTANT BX-MMU4
$55 REG@ CONSTANT BX-MMU5
$56 REG@ CONSTANT BX-MMU6
$57 REG@ CONSTANT BX-MMU7
$5C74 @  CONSTANT BX-TADDR      \ T_ADDR, see BASIC-EXEC-TESTS.f

\ | stands for a quote, which S" cannot hold
CREATE BX-TXT 64 ALLOT
: BX-Q ( a n -- a n )
    >R BX-TXT R@ CMOVE
    BX-TXT R@ + BX-TXT DO
        I C@ [CHAR] | = IF  [CHAR] " I C!  THEN
    LOOP  BX-TXT R> ;

\ no drive in these paths: ":" ends a statement, and "insert c:/x" is
\ cut after the c (a syntax error, 12); .mdv takes no quoted name
: L-STATUS   S" .mdv" BASIC-EXEC ;
: L-NOFILE   S" .mdv insert /nofile.zz" BASIC-EXEC ;
: L-EJECT    S" .mdv eject" BASIC-EXEC ;
: L-DISCARD  S" .mdv discard" BASIC-EXEC ;

\ OPEN# below must never write on a cartridge that is not ours: if the
\ insert fails, whatever is in the driver, it is not tried
0 VARIABLE BX-IN  0 BX-IN !     \ true when our cartridge is in
: L-INSERT ( -- ior )
    S" .mdv insert /bxtest.mdr" BASIC-EXEC  DUP 0= BX-IN ! ;

\ a bare name is looked for in the current directory, BASIC's own CD
: L-CD ( -- ior )
    S" CD |c:/|: .mdv insert bxtest.mdr" BX-Q BASIC-EXEC
    DUP 0= BX-IN ! ;
\ always, even if the insert failed: NEEDS and INCLUDE want it
: L-BACK ( -- ior )
    S" CD |c:/tools/vforth|" BX-Q BASIC-EXEC ;

: M-OPEN ( s -- ior )           \ a new name is written, an old one read
    BX-IN @ IF  >R S" D>M>bxfile" R> OPEN#  ELSE  DROP -99  THEN ;
: M-WRITE ( -- )
    BX-IN @ IF  4 SELECT  72 EMITC  0 EMITC  105 EMITC  VIDEO  THEN ;

L-EJECT DROP                    \ 255 when there is nothing to eject

TESTING \ status and errors

T{ L-STATUS -> 0 }T
T{ L-NOFILE -> 255 }T           \ "Cannot open the file"
T{ L-EJECT -> 255 }T            \ "No cartridge"

TESTING \ insert, write, eject

T{ L-INSERT -> 0 }T
T{ 4 M-OPEN -> 0 }T
T{ L-EJECT -> 255 }T            \ "Close the channels first"
T{ M-WRITE -> }T
T{ 4 CLOSE# -> 0 }T
T{ L-STATUS -> 0 }T             \ prints "(changed)"
T{ L-EJECT -> 0 }T              \ "Saved and ejected"

TESTING \ insert again by its bare name, read back

T{ L-CD -> 0 }T
T{ L-BACK -> 0 }T
T{ 5 M-OPEN -> 0 }T
T{ 5 INKEY# -> 72 0 }T
T{ 5 INKEY# -> 0 0 }T
T{ 5 INKEY# -> 105 0 }T
T{ 5 INKEY# NIP 0= -> 0 }T      \ end of file: an error, not a byte
T{ 5 CLOSE# -> 0 }T
T{ L-DISCARD -> 0 }T

TESTING \ everything put back

T{ $54 REG@ -> BX-MMU4 }T
T{ $55 REG@ -> BX-MMU5 }T
T{ $56 REG@ -> BX-MMU6 }T
T{ $57 REG@ -> BX-MMU7 }T
T{ $5C74 @ -> BX-TADDR }T
T{ 300 BLOCK 0= -> 0 }T
T{ BX-FILE 1+ F_UNLINK -> 0 }T

CR .( BASIC-EXEC-MDV-TESTS done ) CR

