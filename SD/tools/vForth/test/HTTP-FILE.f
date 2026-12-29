\
\ HTTP-FILE.f
\
\ HTTP-SAVE and HTTP-POST of lib/HTTP.f, checked byte by byte. On the
\ PC run util/http-test-server.py, with --lan for the real Next. Then:
\
\   INCLUDE TEST/HTTP-FILE.F
\   HOST" 192.168.1.5"    only for the Next: the address of the PC
\   7 TRY                 bytes of 7 bits: the ESP of CSpect has no more
\   8 TRY                 all the values, on the real Next
\
\   8 PICTURE             a SCREEN$ (7 PICTURE on CSpect: one column of
\                         pixels in eight is missing). A key ends it
\
\ Each line must end in ok, the last one is  0 wrong . The file HTTP.TMP
\ is left on the SD card, to be compared on the PC too.
\

NEEDS HTTP
NEEDS LAYER0
NEEDS LAYER12
NEEDS IDE_MODE@

MARKER NO-TRY

DECIMAL

8766 CONSTANT H-PORT
VARIABLE H-SIZE   20000 H-SIZE !    \ of the file: three 8K-pages
5000 CONSTANT H-POSTED              \ three sends, 2048 at most each
CREATE H-HOST  32 ALLOT             \ a counted string
CREATE H-ECHO  ," /echo"
CREATE H-NONE  ," /none"
CREATE H-CUT   ," /short"
CREATE H-SCR   ," /screen/8"        \ the digit is set by PICTURE
CREATE H-FILE  ," HTTP.TMP"
CREATE H-BAD   ," no-such-dir/x.tmp"
CREATE H-JSON  ," application/json"
CREATE H-TYPE  ," Content-Type"
CREATE H-BUF   H-POSTED ALLOT

VARIABLE H-BITS
VARIABLE H-I                        \ which byte comes next
VARIABLE H-DIFF                     \ how many were not as expected
VARIABLE H-WRONG                    \ how many checks failed
VARIABLE H-FH

: HOST"  ( -- )  [CHAR] " WORD  DUP C@ 1+ 32 MIN  H-HOST SWAP CMOVE ;
HOST" localhost"

\ The byte i as util/http-test-server.py makes it
: H-BYTE  ( i -- c )
    DUP 7 *  SWAP 8 RSHIFT +
    H-BITS @ 7 = IF 127 ELSE 255 THEN AND ;

: H-START  ( -- )  0 H-I !  0 H-DIFF ! ;

\ Compare n bytes at a with the next ones of the pattern
: H-CHECK  ( a n -- )
    OVER + SWAP ?DO
        I C@  H-I @ H-BYTE - IF 1 H-DIFF +! THEN
        1 H-I +!
    LOOP ;

: IS  ( got want -- )
    2DUP = IF 2DROP ." ok"
    ELSE 1 H-WRONG +!  ." WRONG: " SWAP U. ." and not " U. THEN CR ;

\ "/7/20000"; it stays good until the next number is converted, and
\ HTTP-GET takes it before converting the port
: H-PATH  ( -- a n )
    H-SIZE @ 0 <# #S [CHAR] / HOLD
    H-BITS @ [CHAR] 0 + HOLD  [CHAR] / HOLD #> ;

: H-GET  ( path-a path-n -- status )
    >R >R  H-HOST COUNT  R> R>  H-PORT HTTP-GET ;

: H-POST  ( n -- status )           \ n bytes of H-BUF
    >R  H-BUF R>  H-HOST COUNT  H-ECHO COUNT  H-PORT HTTP-POST ;

: H-REREAD  ( -- )                  \ the file, from the SD card
    H-START
    H-FILE 1+ PAD 1 F_OPEN  IF DROP ELSE
        H-FH !
        BEGIN
            H-BUF 512 H-FH @ F_READ DROP  DUP
        WHILE
            H-BUF SWAP H-CHECK
        REPEAT
        DROP  H-FH @ F_CLOSE DROP
    THEN ;

: H-BODY  ( -- )                    \ the answer, from memory
    H-START
    BEGIN  H-BUF 512 HTTP-READ DUP  WHILE  H-BUF SWAP H-CHECK  REPEAT
    DROP ;

: H-FILE-TRY  ( -- )
    ." GET: status " H-PATH H-GET  200 IS
    ." whole "       HTTP-END @  0 IS
    ." length "      HTTP-LENGTH DROP  H-SIZE @ IS
    ." a bad name "  H-BAD COUNT HTTP-SAVE  1 IS
    ." HTTP-SAVE "   H-FILE COUNT HTTP-SAVE  0 IS
    HTTP-FREE
    ." nothing to save " H-FILE COUNT HTTP-SAVE  3 IS
    H-REREAD
    ." bytes in the file " H-I @  H-SIZE @ IS
    ." different "         H-DIFF @  0 IS ;

: H-POST-TRY  ( -- )
    H-POSTED 0 DO I H-BYTE  H-BUF I + C! LOOP
    H-JSON COUNT HTTP-TYPE
    ." POST: status " H-POSTED H-POST  200 IS
    ." type sent "    H-TYPE COUNT HTTP-FIELD
    IF H-JSON COUNT COMPARE ELSE -1 THEN  0 IS
    H-BODY
    ." bytes back "   H-I @  H-POSTED IS
    ." different "    H-DIFF @  0 IS
    ." empty POST "   0 H-POST  200 IS
    ." its length "   HTTP-LENGTH DROP  0 IS
    HTTP-FREE
    HT-FORM COUNT HTTP-TYPE ;       \ the type HTTP.f starts with

: TRY  ( 7 | 8 -- )
    H-BITS !  0 H-WRONG !  CR
    ." ESP-INIT " ESP-INIT  0 IS
    H-FILE-TRY
    ." GET of nothing " H-NONE COUNT H-GET  404 IS
    ." a body cut short " H-CUT COUNT H-GET  200 IS
    ." HTTP-END tells "   HTTP-END @  -1 IS
    H-POST-TRY
    CR H-WRONG @ . ." wrong" CR ;

\ _________________________________________________________
\
\ A SCREEN$: 6144 bytes of pixels and 768 of colours, which is how the
\ ULA has them from $4000 on, so the body goes there as it is.
16384 CONSTANT H-VIDEO
6912  CONSTANT H-VSIZE
VARIABLE H-MODE

\ IDE_MODE@ gives layer and sub-mode in the bits 1:0 and 3:2 of a;
\ IDE_MODE! wants them in the high and in the low byte. LAYER12, the
\ one vForth starts with, sets the width of the characters too.
: H-MODE@  ( -- )  IDE_MODE@ H-MODE ! 2DROP DROP ;
: H-MODE!  ( -- )
    H-MODE @ 9 = IF LAYER12 ELSE
        H-MODE @ 3 AND 256 *  H-MODE @ 2 RSHIFT +  IDE_MODE!
    THEN ;

\ Forget a key pressed before now, or the picture would go at once: bit
\ 5 of FLAGS ($5C3B) is how the interrupt tells KEY that one has come.
: H-NOKEY  ( -- )  $5C3B C@ $DF AND $5C3B C! ;

\ Show the body, then send the video memory back to the server, which
\ says 200 only if it is the picture it sent. Nothing may be printed
\ in the meantime: it would be on the picture.
: H-SHOW  ( -- n status )
    H-MODE@  LAYER0
    H-VIDEO H-VSIZE HTTP-READ
    H-VIDEO H-VSIZE  H-HOST COUNT  H-SCR COUNT  H-PORT HTTP-POST
    H-NOKEY KEY DROP
    H-MODE!  CLS ;

: PICTURE  ( 7 | 8 -- )             \ not SCR: the core has one
    [CHAR] 0 +  H-SCR COUNT + 1- C!
    0 H-WRONG !  CR
    ." ESP-INIT " ESP-INIT  0 IS
    ." SCREEN$: status " H-SCR COUNT H-GET  200 IS
    ." whole "           HTTP-END @  0 IS
    H-WRONG @ 0= IF
        H-SHOW
        ." as the server sent it " 200 IS
        ." bytes shown "           H-VSIZE IS
    THEN
    HTTP-FREE
    CR H-WRONG @ . ." wrong" CR ;
