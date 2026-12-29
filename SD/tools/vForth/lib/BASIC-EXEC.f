\
\ BASIC-EXEC.f
\
.( BASIC-EXEC )
\
\ Run a NextBASIC command line from vForth, as if typed at the
\ NextBASIC prompt without a line number:
\
\   BASIC-EXEC ( a n -- ior )  run the line a n
\   BASIC"     ( -- )          run the text up to the next "
\
\     BASIC" BORDER 2: PAPER 6"
\     S" .mdv" BASIC-EXEC .
\
\ On LAYER 1,2, vForth's usual screen, the border takes the colour of
\ PAPER: BORDER runs and answers OK, but shows only on another LAYER.
\ To see that it did run, read BORDCR: $5C48 C@ 8 / 7 AND .
\
\ ior is the number of BASIC's report: 0 "OK", 1-9, then 10 for "A",
\ 11 for "B", ... 20 for "K Invalid colour" (ERR_NR + 1). 12 is also
\ what a syntax error gives ("C Nonsense in BASIC"). -1: NextZXOS
\ refused to tokenise (before v2.01 it cannot). 4 ("Out of memory"):
\ no room for the line, here or in BASIC's workspace. -2: in the DOT,
\ a dot-command in the line, which is not run at all. 255: a
\ dot-command failed; its own message is lost.
\ BASIC" stops with ?ERROR on any ior but 0, showing the report code:
\   #68 NextBASIC report.               (after the letter or number)
\   #69 Needs NextZXOS 2.01 or later.   (ior -1)
\   #70 No dot-commands in .vforth.     (ior -2, DOT only)
\   #71 Dot-command error.              (ior 255)
\
\ A dot-command must not call NextZXOS through M_P3DOS itself: it would
\ be a call inside the one BASIC-EXEC is making, and the machine
\ resets. .install and .mem do (MAME, 2026-12-24), and .ls and .mdr
\ hold such calls too: run these with DOT-EXEC (lib/DOT-EXEC.f), which
\ has no such limit. .date, .time and .mdv do not.
\ ":" ends a statement also after a dot-command: a path with a drive,
\ c:/x, is cut unless in quotes, and not every dot takes quotes.
\
\ Some commands destroy vForth and cannot be stopped from here: CLEAR,
\ NEW, RUN, LOAD of a program, GO TO, a BANK on vForth's pages...
\ Plan and tests on MAME: planners/DOT-EXEC-PLAN.md.
\
\ How it works. Two NextZXOS calls through M_P3DOS ($94), as OPEN# of
\ lib/STREAM.f, on BASIC's own stack, with pages 0 and 1 on MMU6 and
\ MMU7 (what BASIC has there):
\ 1. IDE_TOKENISER ($01D8) turns the text into a tokenised line: BASIC
\    keeps keywords as one byte (BORDER is $FE) and numbers with their
\    5-byte binary form after the digits. The text is given as an 8K
\    page and an offset in it; the line comes out at E_LINE, in BASIC's
\    workspace, and has to be given back with RECLAIM_2 ($19E8) at the
\    end, or E_LINE stays dirty for BASIC.
\ 2. IDE_BASIC ($01C0) runs that line. An error does not fall back to
\    BASIC: the call returns with the report in ERR_NR (code - 1, $FF
\    for OK), which must be set back to $FF before BASIC sees it.
\

NEEDS STREAM
NEEDS PARSE
NEEDS H"
NEEDS (H")

MARKER NO-BASIC-EXEC

\ resolve a forward "jr" whose offset byte is at a: jump to HERE
: (BX-JR) ( a -- )
    HERE OVER 1+ - SWAP C! ;

\ (BASIC-EXEC) ( off page -- ior )
\ Tokenise the text at offset off of 8K page page (closed by $0D),
\ run it, give the workspace back. ior as BASIC-EXEC.
\ The text cannot sit in the heap: during the calls page 1 is on MMU7.
CODE (BASIC-EXEC) ( off page -- ior )
    $C5 C,                      \ push bc            ; IP
    $D5 C,                      \ push de            ; RP
    $DD C, $E5 C,               \ push ix            ; next, and M_P3DOS
\ Interrupts stay off from here until SP is BASIC's: below, SP climbs
\ over the three registers just saved, and an interrupt taken there
\ would push its return address on them. An ei stood here until
\ 2026-12-26 (found by reading the code, never seen to fail).
    (STREAM-MMU7,)              \ di, A = heap page
    $08 C,                      \ ex af, af'         ; kept in A'
    $ED C, $73 C, $2C +ORIGIN , \ ld (SP_Saved), sp
    $21 C, 6 ,                  \ ld hl, 6
    $39 C,                      \ add hl, sp
    $F9 C,                      \ ld sp, hl          ; on page
    $C1 C,                      \ pop bc             ; C = page
    $06 C, 0 C,                 \ ld b, 0            ; B = 0: tokenise
    $E1 C,                      \ pop hl             ; HL = offset
    $D9 C,                      \ exx                ; M_P3DOS takes the
\                                 call's BC DE HL from B'C' D'E' H'L'
    (STREAM-BASIC,)             \ di, pages 0 1 on MMU6 MMU7
    $ED C, $7B C, 8 +ORIGIN ,   \ ld sp, (SP_Basic)  ; BASIC's stack
    $FB C,                      \ ei
    $08 C,                      \ ex af, af'
    $F5 C,                      \ push af            ; heap page
\ T_ADDR is BASIC's bookmark in its syntax table: what the statement
\ being run still expects. vForth is called from the middle of one, IF
\ USR A THEN, and the statements run below move the bookmark: unless it
\ is put back, on BASIC the IF goes on with the parameters of the last
\ of them and stops with a senseless report at 150:1, "B Integer out of
\ range" after BORDER, "4 Out of memory" after LET (found on MAME,
\ 2026-12-24).
    $2A C, $5C74 ,              \ ld hl, (T_ADDR)
    $E5 C,                      \ push hl
\ IDE_TOKENISER ($01D8), B=0: in C = page, HL = offset of the text;
\ out Fc=1 done, HL = (E_LINE) = the line, BC = its length with the
\ $0D, Fz=0 good, Fz=1 syntax error; Fc=0 refused (A = rc_badparam)
    $11 C, $01D8 ,              \ ld de, $01D8       ; IDE_TOKENISER
    $0E C, 0 C,                 \ ld c, 0            ; RAM bank 0 on top
    $F3 C, $CF C, $94 C, $FB C, \ di rst 8 db $94 ei ; M_P3DOS
    $30 C, HERE 0 C,            \ jr nc, refused
    $C5 C,                      \ push bc            ; length, to reclaim
    $28 C, HERE 0 C,            \ jr z, syntax
\ IDE_BASIC ($01C0): in HL = the tokenised line; out Fc=1 always,
\ ERR_NR = report code - 1 ($FF OK). E_LINE is read again instead of
\ keeping HL: a command that makes room in BASIC's memory moves the
\ line, and the ROM keeps E_LINE up to date.
\ The API warns against running IDE_BASIC from LET v=USR x: BASIC has
\ already chosen the variable to assign (DEST, STRLEN, FLAGX) and a LET
\ run by IDE_BASIC changes it. So since 2026-12-14 Forth18.bas starts
\ vForth with IF USR A THEN (line 150), no longer LET A=USR A; the DOT
\ is a dot-command, with no LET around it.
    $D9 C,                      \ exx
    $2A C, $5C59 ,              \ ld hl, (E_LINE)    ; H'L' = the line
    $D9 C,                      \ exx
    $11 C, $01C0 ,              \ ld de, $01C0       ; IDE_BASIC
    $0E C, 0 C,                 \ ld c, 0            ; RAM bank 0 on top
    $F3 C, $CF C, $94 C, $FB C, \ di rst 8 db $94 ei ; M_P3DOS
    $3A C, $5C3A ,              \ ld a, (ERR_NR)
    $3C C,                      \ inc a              ; report code, $FF->0
    $FD C, $36 C, 0 C, $FF C,   \ ld (iy+0), $FF     ; ERR_NR = OK
    $5F C,                      \ ld e, a
    $16 C, 0 C,                 \ ld d, 0            ; DE = ior
    $18 C, HERE 0 C,            \ jr reclaim
    SWAP (BX-JR)                \ syntax:
    $11 C, 12 ,                 \ ld de, 12          ; C Nonsense in BASIC
    (BX-JR)                     \ reclaim:
\ RECLAIM_2 ($19E8, 48K ROM): HL = first byte, BC = how many
    $C1 C,                      \ pop bc             ; length
    $D5 C,                      \ push de            ; ior
    $2A C, $5C59 ,              \ ld hl, (E_LINE)
    $19E8 (STREAM-ROM,)         \ call RECLAIM_2
    $D1 C,                      \ pop de             ; ior
    $18 C, HERE 0 C,            \ jr done
    SWAP (BX-JR)                \ refused:
    $11 C, -1 ,                 \ ld de, -1
    (BX-JR)                     \ done:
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
    $F1 C,                      \ pop af             ; drop page
    $F1 C,                      \ pop af             ; drop offset
    $E5 C,                      \ push hl            ; ior
    $DD C, $E9 C,               \ jp (ix)
    SMUDGE

\ Where the text goes: PAD, or the start of the next 8K page when the
\ text (n bytes with the $0D) would cross into it: the tokeniser
\ reads a single page.
: (BX-BUF) ( n -- a )
    PAD DUP $1FFF AND ROT +     \ pad end-offset
    $2000 SWAP U< IF  $1FFF OR 1+  THEN ;

\ Room for n bytes at a, below the data stack; and room in BASIC's
\ workspace for the tokenised line, at most about four times the
\ text (each number grows by its 5-byte form): in the DOT, $8000 and
\ up is not BASIC's (lib/STREAM.f, (STREAM-ROOM?)). In DOES STKEND
\ stays below RAMTOP $61FF, so the second test always holds there.
: (BX-ROOM?) ( n a -- f )
    OVER + SP@ $40 - U<
    SWAP 4 * $5C65 @ + $7F00 U<  AND ;

\ copy the text to buf and close it with ENTER ($0D), as the tokeniser
\ wants it
: (BX-TEXT) ( a n buf -- )
    2DUP + >R  SWAP CMOVE  $0D R> C! ;

\ an address in 64K as offset and 8K page: the page is in the MMU
\ register of its slot, NextReg $50 + address / $2000
: (BX-PAGE) ( a -- off page )
    DUP $1FFF AND  SWAP 13 RSHIFT $50 + REG@ ;

\ In the DOT the first error while a line runs closes every open file;
\ the next ones close nothing (MAME, 2026-12-24, with three files).
\ Likely reason: NextZXOS tidies up after a dot-command that ends in an
\ error, and takes .vforth for ended, once. What can be done here is to
\ open the block file again, at once, or BLOCK, LOAD and the error
\ messages fail: BLK-FH still holds a number that is closed. On the
\ later errors BLK-INIT is not needed but does no harm.
\ The other files are lost: the one being INCLUDEd too, which stops
\ with "F_GETLINE pos error". To run failing lines from a file, give
\ one at the prompt before: BASIC" BORDER 9"
\ BLK-INIT opens the block file by its bare name: in the DOT do not
\ leave vForth's directory with CD on a line that may fail, or BLK-INIT
\ falls back to BASIC.
: (BX-BLOCKS) ( ior -- ior )
    DUP STREAM-DOT? AND IF  BLK-INIT  THEN ;

\ Is there a dot-command in the text? In the DOT it must not run: a
\ dot-command is loaded at $2000-$3FFF, where .vforth itself is running,
\ and overwrites it. The text is searched, outside the quotes, for
\ - a dot where a statement begins, that is as the first character or
\   after a colon: no number can be there, so .48k counts too;
\ - a dot elsewhere with no digit on either side: it follows THEN or
\   the like. With a digit it is a decimal point: PRINT .5
\ Not seen: IF x THEN .48k (it looks like a number), and dot-commands
\ in the lines of a program that the text calls (PROC, GO SUB).
VARIABLE BX-QUOTE               \ true inside a string
VARIABLE BX-LAST                \ last character but blanks

: (BX-DIGIT?) ( c -- f )
    [CHAR] 0 - 10 U< ;          \ below "0" it wraps to a large number

: (BX-DOT) ( a -- f )           \ a dot, outside quotes, is at a
    BX-LAST @ [CHAR] : = IF
        DROP -1
    ELSE
        DUP 1- C@ (BX-DIGIT?)  SWAP 1+ C@ (BX-DIGIT?)  OR NOT
    THEN ;

: (BX-DOT?) ( a n -- f )
    0 BX-QUOTE !
    [CHAR] : BX-LAST !          \ the start is as after a colon
    0 -ROT  OVER + SWAP ?DO     ( f )
        I C@                    ( f c )
        DUP [CHAR] " = IF  BX-QUOTE @ NOT BX-QUOTE !  THEN
        DUP [CHAR] . =  BX-QUOTE @ NOT  AND IF
            I (BX-DOT)  ROT OR SWAP
        THEN
        DUP BL = IF  DROP  ELSE  BX-LAST !  THEN
    LOOP ;

: (BX-RUN) ( a n -- ior )
    DUP 1+ (BX-BUF)             \ a n buf
    2DUP (BX-ROOM?) IF
        DUP >R (BX-TEXT)
        R> (BX-PAGE) (BASIC-EXEC)  (BX-BLOCKS)
    ELSE
        DROP 2DROP 4            \ "4 Out of memory"
    THEN ;

: BASIC-EXEC ( a n -- ior )
    STREAM-DOT? IF  2DUP (BX-DOT?)  ELSE  0  THEN
    IF  2DROP -2  ELSE  (BX-RUN)  THEN ;

\ The letter BASIC shows for a report, 0 if there is none. After "R"
\ (27) the manual goes on with small letters, and "a" is 29, not 28:
\ PLAY gave 32 for "d Too many parentheses", 39 for "k Invalid note",
\ 42 for "n Out of range" (MAME, 2026-12-24). The last one is "o", 43.
: (BX-LETTER) ( ior -- c | 0 )
    DUP 9 >  OVER 28 <  AND IF  55 +  ELSE      \ 10 -> "A"
    DUP 28 >  OVER 44 <  AND IF  68 +  ELSE     \ 29 -> "a"
    DROP 0  THEN THEN ;

\ The report code as text: the letter, or else the number in decimal,
\ whatever BASE is: 0-9 as BASIC does, and the reports BASIC shows
\ with no code, as 98 "No DEFPROC".
: (BX-CODE) ( ior -- a n )
    BASE @ SWAP  DECIMAL        ( base ior )
    <#  DUP (BX-LETTER) ?DUP
    IF  HOLD 0  ELSE  0 #S  THEN  #>
    ROT BASE ! ;

\ ?ERROR prints the counted string at HERE before the message: put
\ the report code there, as in "K? NextBASIC report."
\ 255 is no report of BASIC: it is what a failed dot-command leaves
\ (ERR_NR = 254, seen on MAME), so it has a message of its own.
: (BASIC") ( a n -- )
    BASIC-EXEC ?DUP IF
        DUP -2 = 70 ?ERROR
        DUP 0< 69 ?ERROR
        DUP 255 = 71 ?ERROR
        (BX-CODE)  DUP HERE C!  HERE 1+ SWAP CMOVE
        1 68 ?ERROR
    THEN ;

\ compiled, the text is kept in the heap as S" does and copied to PAD
\ at run time; interpreted, PARSE leaves it where it was read (TIB or
\ a block buffer), with no heap used
: BASIC" ( -- )
    STATE @ IF
        COMPILE (H")  H" ,  COMPILE (BASIC")
    ELSE
        [CHAR] " PARSE (BASIC")
    THEN ; IMMEDIATE
