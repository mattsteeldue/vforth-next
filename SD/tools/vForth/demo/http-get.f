\
\ http-get.f
\
\ Read a page of the web as text.
\
\   INCLUDE DEMO/HTTP-GET.F
\   WEB example.com /                   the / alone may be left out
\   WEB 192.168.1.5:8000 /notes.txt     a server on another port
\
\   WEB-SAVE example.com / page.htm     the body goes to a file
\
\ WEB shows the status, the type, the length and then the body: tags and
\ all, this is not a browser. Only http, not https. BREAK stops it.
\ _________________________________________________________

NEEDS HTTP

DECIMAL

\ In the dictionary: the body is in pages that come and go in MMU7
CREATE W-HOST  80 ALLOT
CREATE W-PATH  80 ALLOT
CREATE W-FILE  80 ALLOT
CREATE W-BUF   64 ALLOT
CREATE W-TYPE  ," Content-Type"
VARIABLE W-PORT

\ Take the next word of the line as a counted string at a
: W-WORD  ( a -- )
    BL WORD  DUP C@ 79 MIN  SWAP OVER 1+  \ a n s n+1
    >R 2 PICK R> CMOVE  SWAP C!
;

\ Split host:port, if there is a port. The digits after the colon are
\ read here, so that BASE does not matter.
: W-SPLIT  ( -- )
    80 W-PORT !
    W-HOST C@ 0 ?DO
        W-HOST 1+ I + C@ [CHAR] : =
        IF
            0  W-HOST COUNT +  W-HOST 2+ I +
            ?DO 10 * I C@ [CHAR] 0 - + LOOP
            W-PORT !
            I W-HOST C!                 \ the host ends before the colon
            LEAVE
        THEN
    LOOP
;

\ A character of a text file: LF is the end of line, CR is skipped, and
\ what the screen would take for a control code is a dot
: W-EMIT  ( c -- )
    DUP $0A = IF DROP CR ELSE
    DUP $0D = IF DROP ELSE
    DUP BL < OVER 126 > OR IF DROP [CHAR] . THEN EMIT
    THEN THEN
;

: W-BODY  ( -- )
    BEGIN
        W-BUF 64 HTTP-READ  ?TERMINAL 0= AND
        ?DUP
    WHILE
        W-BUF + W-BUF DO I C@ W-EMIT LOOP
    REPEAT
;

\ No path on the line: take "/", the home page. At the end of a line
\ BL WORD gives not an empty string but one byte $00, and a server
\ answers 400 to a request with that (example.com, 2026-12-29).
: W-HOME  ( -- )
    W-PATH 1+ C@ BL < IF
        1 W-PATH C!  [CHAR] / W-PATH 1+ C!
    THEN
;

\ Read host and path, ask, and show how it went; f = 0 no answer
: W-ASK  ( -- status f )
    W-HOST W-WORD  W-PATH W-WORD  W-HOME  W-SPLIT
    ESP-INIT IF ." The ESP does not answer" 0 0 ELSE
        W-HOST COUNT W-PATH COUNT W-PORT @ HTTP-GET
        CR ." Status " DUP .
        W-TYPE COUNT HTTP-FIELD IF TYPE THEN
        SPACE HTTP-LENGTH D. ." bytes"
        HTTP-END @ IF ." , not whole" THEN CR
        1
    THEN
;

: WEB  ( -- )           \ WEB host path
    W-ASK IF CR W-BODY HTTP-FREE THEN DROP CR
;

\ Only a good answer is saved: a 404 is a page too, and it would take
\ the place of the file already there
: WEB-SAVE  ( -- )      \ WEB-SAVE host path file
    W-ASK                               \ status f
    W-FILE W-WORD                       \ to be read in any case
    IF
        200 = HTTP-END @ 0= AND
        IF
            W-FILE COUNT HTTP-SAVE
            ?DUP IF ." File error " . ELSE ." Saved" THEN
        ELSE ." Not saved"
        THEN
        HTTP-FREE
    ELSE DROP
    THEN CR
;
