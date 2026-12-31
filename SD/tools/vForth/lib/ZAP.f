\
\ lib/ZAP.f
\

.( ZAP ) 

\ save a few files suitable to be used in a Basic loader 
\ for standalone execution of without vForth itself.

\ Usage:
\ ZAP filename

\ Example:
\ INCLUDE DEMO/CHOMP-CHOMP.F
\ NEEDS ZAP 
\ ZAP GAME
\
\ The image boots straight into cccc and can only leave through BYE:
\ at the end of cccc, and on any error (ERROR, ABORT, ABORT") too.
\ It is saved with WARNING at 0, so an error shows "msg#n" and never
\ looks for the block file. The live session is left as it was.
\
\ The heap is saved one 16K bank per file, as many as HP has reached:
\ cccc-heap.bin is bank 16, cccc-heap1.bin bank 17, and so on to 19.
\ A bank used for data beyond HP is not seen: save it by hand after
\ ZAP, with its BASIC number, e.g.   19 SAVE-BANK
\
\ NEEDS ZAP must come last: the image is the dictionary as it was just
\ before NEEDS ZAP (what the marker NO-ZAP would give back), so ZAP
\ itself, and anything defined after it, stays out of the deliverable.
\
\ Error #14 "Patching the wrong definition": COLD or ABORT are not in
\ the state ZAP expects (e.g. a previous ZAP was interrupted).
\ Error #10 "Wrong array index": SAVE-BANK takes 16, 17, 18 or 19.
\ Error #67 "defined after NEEDS ZAP": the word to launch would not be
\ in the image.  Message #67 is reserved here.
\
\ Under .vforth (the DOT variant, 0 +ORIGIN is $2000) ZAP cccc writes
\ instead one file, cccc, a dot-command in the current directory
\ (/tools/vForth, where .vforth sets it): copy it to /dot, or launch it
\ with its path.  The file is the 8K core, then the heap pages up to
\ the one holding HP, the dictionary from $8000 and the user area, the
\ segments step 7 of the DOT prologue reads (L2.asm, Load_Segments).
\ The dot never changes video mode: it prints after what is on the
\ screen, as .ls does after LIST:.  What follows its name on the
\ command line (up to : or ENTER) is in the TIB when cccc starts, so
\ BL WORD reads it as from the prompt:   .mdrcat M2.MDR
\ Plan: planners/DOT-COMPILER-PLAN.md.

MARKER NO-ZAP

NEEDS [']

BASE @

DECIMAL

\ DOT only: the word to launch, and the word COLD runs first, that puts
\ the command line in the TIB and runs it.  They follow the marker, so
\ the DOES image never has them; the DOT image keeps their code, from
\ ZAP-LIMIT up to ZAP-END, with its DP at ZAP-END, but not their names.
\ Param_From_Basic is the literal AUTOEXEC opens (L3.asm of the DOT).
VARIABLE ZAP-XT
' AUTOEXEC >BODY 12 +           CONSTANT ZAP-PARAM-LIT

: ZAP-ARGS ( -- )
    ZAP-PARAM-LIT @  TIB @  80 CMOVE
    0 TIB @ 80 + C!
    0 >IN !  0 BLK !  0 SOURCE-ID !
    ZAP-XT @ EXECUTE
;

HERE                            CONSTANT ZAP-END

VARIABLE LEN
\ a name is 31 characters at most (WIDTH): the longest suffix fits
CREATE FN 48 ALLOT

CREATE S-CORE   ," -core.bin"  
CREATE S-USER   ," -user.bin"  
CREATE S-HEAP   ," -heap.bin"  
\ the digit is set by SAVE-BANK
CREATE S-HEAP-N ," -heap1.bin"

8192 CONSTANT PAGE-SIZE


\ Display FN string
: .FN ( -- )
    FN 48 TYPE CR
;


\ address of the first cell holding xt2
\ in the body of the colon-definition xt1
\ it steps by bytes: an inline string (ERROR has one) shifts the cells
: CELL-OF ( xt1 xt2 -- a )
    SWAP >BODY                  \ xt2 a
    BEGIN
        2DUP @ -
    WHILE
        1+
    REPEAT
    NIP
;


\ The cells a standalone image needs changed:
\ COLD begins with two NOOPs, there to be patched;
\ ERROR ends in QUIT;
\ ABORT ends in NOOP (it was AUTOEXEC at first boot) and QUIT.
' COLD >BODY                    CONSTANT COLD-SLOT
' ERROR ' QUIT CELL-OF          CONSTANT ERROR-SLOT
' ABORT ' QUIT CELL-OF CELL-    CONSTANT ABORT-SLOT

\ the QUIT found in ERROR is the real one if EXIT follows it
ERROR-SLOT CELL+ @ ' EXIT - 14 ?ERROR


\ The dictionary before NEEDS ZAP.  MARKER (L3.asm) keeps in the body
\ of NO-ZAP: VOC-LINK, CURRENT, CONTEXT, the NFA of NO-ZAP itself (HP
\ then) and the LATEST NO-ZAP replaced; DP then is where NO-ZAP starts.
' NO-ZAP >BODY                  CONSTANT ZAP-MARK
' NO-ZAP 2-                     CONSTANT ZAP-LIMIT

\ the live values of the cells ZAP-IMAGE replaces
CREATE ZAP-LIVE-CELLS 12 ALLOT


\ give the session the dictionary of the image: the one before NEEDS
\ ZAP, as NO-ZAP would, but keeping the live values in ZAP-LIVE-CELLS.
\ DP goes down too, so PAD with it: nothing may use PAD meanwhile.
: ZAP-IMAGE ( -- )
    ZAP-LIVE-CELLS >R
    VOC-LINK @  R@        !     ZAP-MARK            @ VOC-LINK !
    CURRENT @   R@ 2+     !     ZAP-MARK 2+         @ CURRENT !
    CONTEXT @   R@ 4 +    !     ZAP-MARK 4 +        @ CONTEXT !
    HP @        R@ 6 +    !     ZAP-MARK 6 +        @ HP !
    DP @        R@ 8 +    !     ZAP-LIMIT             DP !
    CURRENT @ @ R> 10 +   !     ZAP-MARK 8 +        @ CURRENT @ !
;


\ and give the live session its dictionary back
: ZAP-LIVE ( -- )
    ZAP-LIVE-CELLS >R
    R@ 10 + @ CURRENT @ !
    R@ 8 +  @ DP !
    R@ 6 +  @ HP !
    R@ 4 +  @ CONTEXT !
    R@ 2+   @ CURRENT !
    R>      @ VOC-LINK !
;


\ true if COLD or ABORT are not as a live session keeps them
: ?PATCHED ( -- f )
    COLD-SLOT       @ ['] NOOP -
    COLD-SLOT CELL+ @ ['] NOOP - OR
    ABORT-SLOT      @ ['] NOOP - OR
;


\ make the image run xt at COLD and leave through BYE,
\ never through the QUIT prompt
: ZAP-PATCH ( xt -- )
    COLD-SLOT !
    ['] BYE COLD-SLOT CELL+ !
    ['] BYE ERROR-SLOT !
    ['] BYE ABORT-SLOT !
;


\ give the live session its own cells back
: ZAP-UNPATCH ( -- )
    ['] NOOP COLD-SLOT !
    ['] NOOP COLD-SLOT CELL+ !
    ['] QUIT ERROR-SLOT !
    ['] NOOP ABORT-SLOT !
;


\ open file named in FN
\ it creates a new file, or overwrite it
\ return file-handle
: ZAP-OPEN ( -- fh )
    FN PAD 10 - %1110 F_OPEN    \ u f
    \ test for NextZXOS Open error
    41 ?ERROR                   \ u
;


\ given a counted string, compose filename
\ return filehandle
: OPEN-FN ( a -- fh )
    COUNT 1+                \ a1 n      the NUL of ," comes along
    FN LEN @ +              \ a1 n a2
    SWAP CMOVE              
    ZAP-OPEN 
    .FN 
;


\ write chunk, return the error flag only
: WRITE ( a n fh -- f )
    F_WRITE NIP
;


\ close filehandle, then report a write error f, or a close error
: CLOSE-CHECK ( f fh -- )
    F_CLOSE                 \ f1 f2
    SWAP 47 ?ERROR
    42 ?ERROR
;


\ write chunk and close filehandle
: WRITE-CLOSE ( a n fh -- )
    DUP >R WRITE
    R> CLOSE-CHECK
;


\ save core part in file "cccc-core.bin", up to ZAP-LIMIT
\ the patch lasts for the write alone: no error can be raised meanwhile
\ the latest-word cell of CURRENT is in the core: ZAP-IMAGE sets it
: SAVE-CORE ( xt -- )
    S-CORE                  \ xt a
    OPEN-FN >R              \ xt
    ZAP-PATCH ZAP-IMAGE     \
    0 +ORIGIN HERE OVER -   \ a n
    R@ WRITE                \ f
    ZAP-LIVE ZAP-UNPATCH
    R> CLOSE-CHECK
;


\ save user part in file "cccc-user.bin"
\ WARNING is 0 for the write alone, as for the patch in SAVE-CORE
: SAVE-USER ( -- )
    \ no buffer may be left marked for update in the image
    FLUSH
    S-USER                  \ a
    OPEN-FN >R              \
    WARNING @  0 WARNING !  \ w
    ZAP-IMAGE               \ w     DP, HP and the vocabularies
    R0 @ $E000 OVER -       \ w a n
    R@ WRITE                \ w f
    ZAP-LIVE
    SWAP WARNING !          \ f
    R> CLOSE-CHECK
;


\ counted suffix of the file for heap bank u (0 to 3)
: HEAP-SUFFIX ( u -- a )
    DUP IF
        48 + S-HEAP-N 6 + C!
        S-HEAP-N
    ELSE
        DROP S-HEAP
    THEN
;


\ save the 16K bank n (16 to 19, as BASIC numbers them) in file
\ "cccc-heap.bin" for bank 16, "cccc-heapu.bin" for bank 16+u
\ a bank is two 8K pages: each one is mapped just before its write
: SAVE-BANK ( n -- )
    16 -                    \ u
    3 OVER U< 10 ?ERROR
    DUP HEAP-SUFFIX         \ u a
    OPEN-FN >R              \ u
    14 LSHIFT               \ ha
    DUP FAR PAGE-SIZE       \ ha a7 n
    R@ WRITE                \ ha f
    SWAP PAGE-SIZE +        \ f ha
    FAR PAGE-SIZE           \ f a7 n
    R@ WRITE OR             \ f
    R> CLOSE-CHECK
;


\ number of 16K banks the heap of the image takes, HP included: the HP
\ before NEEDS ZAP, the one saved in "cccc-user.bin"
\ a BASIC loader gets the same from the image: INT (hp/16384)+1
: HEAP-BANKS ( -- n )
    ZAP-MARK 6 + @ 14 RSHIFT 1+
;


\ save bank # 16 and successors
: SAVE-HEAP ( -- )
    HEAP-BANKS 0 DO
        I 16 + SAVE-BANK
    LOOP
;


\ ---- DOT variant ----

\ the address n bytes before ColdRoutine, the jp target at 0 +ORIGIN 1+
\ the DOT prologue fixes these distances with ASSERTs (L2.asm):
\ 73 Set_Layer, 40 Dot_Heap_End, 29 Dot_Dict_Len,
\ 23 Dot_User_Addr, 20 Dot_User_Len; each operand is one byte after
: DOT-AT ( n -- a )
    0 +ORIGIN 2+ @ SWAP -
;


\ true if the DOT prologue is not the one ZAP knows
: ?DOT-CORE ( -- f )
    73 DOT-AT C@ $D9 -          \ exx
    72 DOT-AT C@ $11 -  OR      \ ld de, $01D5
    40 DOT-AT C@ $FE -  OR      \ cp n
    29 DOT-AT C@ $01 -  OR      \ ld bc, nn
    23 DOT-AT C@ $21 -  OR      \ ld hl, nn
    20 DOT-AT C@ $01 -  OR      \ ld bc, nn
    ZAP-PARAM-LIT 2- @ ['] LIT - OR
;


VARIABLE ZAP-FH
VARIABLE ZAP-W
VARIABLE ZAP-P
VARIABLE ZAP-D


\ the segment table of the image, to be set after ZAP-IMAGE: heap pages
\ $20 up to HP, dictionary $8000 (high core first) up to ZAP-END, user
\ area from R0 @;
\ Set_Layer returns at once; no command line left from this session
: DOT-IMAGE ( -- )
    ZAP-END DP !
    28 DOT-AT @ ZAP-D !
    $C9                         72 DOT-AT C!
    HP @ 13 RSHIFT $21 +        39 DOT-AT C!
    ZAP-END $8000 -             28 DOT-AT !
    R0 @                        22 DOT-AT !
    $E000 R0 @ -                19 DOT-AT !
    ZAP-PARAM-LIT @ DUP C@ ZAP-P !  0 SWAP C!
;


\ and the table of .vforth back: page $20 and the high core
: DOT-LIVE ( -- )
    $11     72 DOT-AT C!
    $21     39 DOT-AT C!
    ZAP-D @ 28 DOT-AT !
    0       22 DOT-AT !
    0       19 DOT-AT !
    ZAP-P @ ZAP-PARAM-LIT @ C!
;


\ write n bytes at a, OR the error flag into ZAP-W
: DOT-WRITE ( a n -- )
    ZAP-FH @ WRITE  ZAP-W @ OR ZAP-W !
;


\ write the dot-command FN, as step 7 of the prologue reads it back
\ the patch lasts for the writes alone: no error can be raised meanwhile
: SAVE-DOT ( xt -- )
    ZAP-XT !
    FLUSH
    ZAP-OPEN ZAP-FH !  .FN
    0 ZAP-W !
    WARNING @  0 WARNING !      \ w
    ['] ZAP-ARGS ZAP-PATCH ZAP-IMAGE DOT-IMAGE
    0 +ORIGIN PAGE-SIZE DOT-WRITE
    HP @ 13 RSHIFT 1+ 0 DO
        I 13 LSHIFT FAR PAGE-SIZE DOT-WRITE
    LOOP
    $8000 ZAP-END OVER - DOT-WRITE
    R0 @ $E000 OVER - DOT-WRITE
    DOT-LIVE ZAP-LIVE ZAP-UNPATCH
    WARNING !
    ZAP-W @ ZAP-FH @ CLOSE-CHECK
;


\ The image is saved from R0 up to a fixed $E000: after SYSTEM-DOWN (and
\ NEEDS OVERLAY) that is wrong, and the pages of the overlays would be
\ left out. #17 Can't be executed.
: ZAP ( -- cccc )
    LIMIT @ $E000 - 17 ?ERROR
    '                       \ xt
    DUP ZAP-LIMIT U< 0= 67 ?ERROR
    ?PATCHED 14 ?ERROR
    FN 48 ERASE
    HERE COUNT LEN !        \ a1
    FN LEN @ CMOVE
    0 +ORIGIN $2000 = IF
        ?DOT-CORE 14 ?ERROR
        SAVE-DOT
        EXIT
    THEN
    .( SAVE "HEAP" BANK 16 TO ) HEAP-BANKS 15 + . CR
    .( SAVE "CORE" CODE ) ZAP-LIMIT 0 +ORIGIN DUP U. - U. CR
    .( SAVE "USER" CODE ) $E000 R0 @     DUP U. - U. CR
    SAVE-CORE
    SAVE-USER
    SAVE-HEAP
;


BASE !
