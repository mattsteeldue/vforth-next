( Web requests through the ESP8266 )
\
\ Ask a web server for a page or a file and keep the answer in memory.
\ Send data to it, or write the answer to a file on the SD card.
\ Phases 4-6 of planners/WIFI-HTTP-PLAN.md, on top of lib/TCP.f.
\
\   ESP-INIT      ( -- r )      once, before anything else
\   HTTP-GET      ( host-a host-n path-a path-n port -- status )
\   HTTP-POST     ( body-a body-n host-a host-n path-a path-n port
\                   -- status )  send the body, the answer as HTTP-GET
\   HTTP-TYPE     ( a n -- )    what the body is, "application/json"
\   HTTP-SAVE     ( a n -- r )  write the body received to the file a n
\   HTTP-READ     ( a n -- n2 ) copy the next n bytes of the body to a
\   HTTP-LENGTH   ( -- d )      length of the body
\   HTTP-REWIND   ( -- )        HTTP-READ from the start again
\   HTTP-FIELD    ( a n -- a2 n2 1 | 0 )  a header, "Content-Type"
\   HTTP-FREE     ( -- )        give the memory back
\
\ status is that of the server, 200 or 404 for instance, or below 100:
\     1 2 3  no connection, the outcome of TCP-OPEN or TCP-SEND
\     4      what came is not an HTTP answer
\     5      host and path are too long
\     6      no memory
\ and then HTTP-END says if the answer is whole:
\     0  yes   -1  silence half way, or not as long as Content-Length
\     1  no more room
\
\ The answer goes into 8K-pages given by NextZXOS, HTTP-MAX at most.
\ They are asked for before the connection, and the headers are looked
\ at when all has come: during the reception there is no time for it,
\ since the ESP does not wait and the UART holds 44 ms of data.
\ _________________________________________________________

MARKER NO-HTTP

NEEDS TCP

CREATE HTTP         \ NEEDS anchor

VARIABLE HTTP-MAX           8 HTTP-MAX !        \ pages, 32 at most
VARIABLE HTTP-PATIENCE  10000 HTTP-PATIENCE !   \ silence allowed, ms
VARIABLE HTTP-END           0 HTTP-END !

\ _________________________________________________________
\
\ The 8K-pages. All the words below that map them in MMU7 are called
\ with the page of the caller already saved.
CREATE HT-POOL  32 ALLOT                \ their numbers, one byte each
VARIABLE HT-PAGES       0 HT-PAGES !    \ how many
VARIABLE HT-MMU                         \ the page of the caller

\ rst 8 / db $94 (M_P3DOS), service $01BD IDE_BANK: 8K-pages of RAM.
\ In: H = 0 main memory, L = reason (1 allocate, 3 free), E = page.
\ Out: E = page allocated; f is 0 when all is well.
: HT-BANK  ( page reason -- page2 f )
    SWAP 0 0 $01BD M_P3DOS              \ hl de bc a f
    >R 2DROP SWAP DROP 255 AND R>
;

\ Give back the pages from the n-th on
: HT-TRIM  ( n -- )
    BEGIN
        DUP HT-PAGES @ <
    WHILE
        -1 HT-PAGES +!
        HT-POOL HT-PAGES @ + C@ 3 HT-BANK 2DROP
    REPEAT
    DROP
;

\ Take as many as HTTP-MAX says, or fewer if there are no more
: HT-TAKE  ( -- )
    BEGIN
        HT-PAGES @  HTTP-MAX @ 32 MIN  <
        IF 0 1 HT-BANK 0= ELSE 0 0 THEN
    WHILE
        HT-POOL HT-PAGES @ + C!  1 HT-PAGES +!
    REPEAT
    DROP
;

\ Map the n-th page
: HT-MAP  ( n -- )  HT-POOL + C@ MMU7! ;

\ _________________________________________________________
\
\ The request is put together here, in the dictionary: host and path
\ may be heap strings, at hand only until MMU7 changes.
320 CONSTANT HT-ROOM
CREATE HT-REQ   HT-ROOM ALLOT
VARIABLE HT-LEN
VARIABLE HT-LONG            \ non-zero when something did not fit
VARIABLE HT-HOST            \ where the host is in HT-REQ
VARIABLE HT-HOSTN
VARIABLE HT-PORT

CREATE HT-GET    ," GET "
CREATE HT-POST   ," POST "
CREATE HT-PROTO  ,"  HTTP/1.0"
CREATE HT-HOSTF  ," Host: "
CREATE HT-CLOSE  ," Connection: close"
CREATE HT-TYPEF  ," Content-Type: "
CREATE HT-SIZEF  ," Content-Length: "
CREATE HT-FORM   ," application/x-www-form-urlencoded"

: HT-ADD  ( a n -- )
    DUP HT-LEN @ +  HT-ROOM >
    IF   2DROP 1 HT-LONG !
    ELSE HT-REQ HT-LEN @ + SWAP  DUP HT-LEN +!  CMOVE
    THEN
;

\ Not through PAD: the body of HTTP-POST may well be there
VARIABLE HT-C
: HT-CHAR  ( c -- )  HT-C C!  HT-C 1 HT-ADD ;
: HT-EOL   ( -- )    $0D HT-CHAR $0A HT-CHAR ;

\ Add u in decimal, whatever BASE is
: HT-NUMBER  ( u -- )
    BASE @ >R DECIMAL  0 <# #S #> HT-ADD  R> BASE !
;

\ What kind of data HTTP-POST sends. It stays so until changed; at the
\ start it is that of a web form,  name=value&name2=value2 . Copied
\ here because a n may be a heap string. 63 characters at most.
CREATE HT-TYPE  64 ALLOT
: HTTP-TYPE  ( a n -- )  63 MIN  DUP HT-TYPE C!  HT-TYPE 1+ SWAP CMOVE ;
HT-FORM COUNT HTTP-TYPE

\ The first lines; s is the method, a counted string.
\ HTTP/1.0 and not 1.1: so the server does not send the body in chunks,
\ and closes at the end. The port goes with the host unless it is 80.
: HT-HEAD  ( host-a host-n path-a path-n port s -- )
    SWAP HT-PORT !  0 HT-LEN !  0 HT-LONG !
    COUNT HT-ADD  HT-ADD  HT-PROTO COUNT HT-ADD  HT-EOL
    HT-HOSTF COUNT HT-ADD
    HT-REQ HT-LEN @ + HT-HOST !  DUP HT-HOSTN !  HT-ADD
    HT-PORT @ 80 - IF
        [CHAR] : HT-CHAR  HT-PORT @ HT-NUMBER
    THEN
    HT-EOL
;

\ The last line, and the empty one that ends the headers
: HT-TAIL  ( -- )  HT-CLOSE COUNT HT-ADD HT-EOL  HT-EOL ;

\ _________________________________________________________
\
\ Where the answer ends: HT-LAST bytes in the page number HT-FULL
VARIABLE HT-FULL
VARIABLE HT-LAST

\ Is the last page full? Then go to the next one, if there is one.
: HT-ROOM?  ( -- f )
    HT-LAST @ 8192 -
    IF 1
    ELSE
        HT-FULL @ 1+ HT-PAGES @ <
        IF 1 HT-FULL +!  0 HT-LAST !  1 ELSE 0 THEN
    THEN
;

\ With no room left, one byte more tells whether the answer was over
\ (0), silent (-1), or longer than the memory (1).
: HT-RECV  ( -- n )
    0 HT-FULL !  0 HT-LAST !
    BEGIN
        HT-ROOM?
        IF
            HT-FULL @ HT-MAP
            $E000 HT-LAST @ +  8192 HT-LAST @ -
            HTTP-PATIENCE @ TCP-RECV
            DUP 0> IF HT-LAST +! 0 ELSE 1 THEN
        ELSE
            PAD 1 HTTP-PATIENCE @ TCP-RECV 1
        THEN
    UNTIL
;

\ _________________________________________________________
\
\ Reading back: the next byte is the HT-OFF of the page number HT-PG
VARIABLE HT-PG
VARIABLE HT-OFF
VARIABLE HT-BPG             \ where the body starts
VARIABLE HT-BOFF

\ How many bytes from here to the end of this page, or of the answer
: HT-AVAIL  ( -- n )
    HT-PG @ HT-FULL @ <  HT-OFF @ 8192 =  AND
    IF 1 HT-PG +!  0 HT-OFF ! THEN
    HT-PG @ HT-FULL @ < IF 8192 ELSE HT-LAST @ THEN  HT-OFF @ -
;

: HT-NEXT  ( -- c 1 | 0 )
    HT-AVAIL
    IF HT-PG @ HT-MAP  $E000 HT-OFF @ + C@  1 HT-OFF +!  1 ELSE 0 THEN
;

\ One line of the headers, without CR LF. Of a longer one only the
\ first 128 characters are kept.
128 CONSTANT HT-WIDE
CREATE HT-LINE  HT-WIDE ALLOT
VARIABLE HT-LINEN

: HT-KEEP  ( c -- )
    DUP $0D =  HT-LINEN @ HT-WIDE <  0=  OR
    IF DROP ELSE HT-LINE HT-LINEN @ + C!  1 HT-LINEN +! THEN
;

: HT-GETLINE  ( -- f )      \ 0 when the answer ends before the line
    0 HT-LINEN !
    BEGIN
        HT-NEXT
        IF   DUP $0A = IF DROP 1 1 ELSE HT-KEEP 0 THEN
        ELSE 0 1
        THEN
    UNTIL
;

: HT-START  ( -- )  0 HT-PG !  0 HT-OFF ! ;

: HTTP-REWIND  ( -- )  HT-BPG @ HT-PG !  HT-BOFF @ HT-OFF ! ;

\ The three digits in  HTTP/1.1 200 OK , or 4 if the line is not such
CREATE HT-HTTP  ," HTTP/"

: HT-STATUS  ( -- n )
    HT-LINEN @ 11 >
    IF HT-LINE 5 HT-HTTP COUNT COMPARE 0= ELSE 0 THEN
    IF
        0
        HT-LINE 12 + HT-LINE 9 +
        DO 10 *  I C@ [CHAR] 0 - +  LOOP
    ELSE 4
    THEN
;

\ Read the status and go past the headers, up to the empty line
: HT-PARSE  ( -- status )
    HT-START
    HT-GETLINE IF HT-STATUS ELSE 4 THEN
    BEGIN
        HT-GETLINE
        IF HT-LINEN @ 0= ELSE DROP 4 1 THEN
    UNTIL
    HT-PG @ HT-BPG !  HT-OFF @ HT-BOFF !
;

\ Forget the answer. All at zero: HTTP-READ must find nothing, and not
\ look into pages that by now may belong to someone else.
: HT-CLEAR  ( -- )
    0 HT-TRIM
    0 HT-FULL !  0 HT-LAST !  0 HT-BPG !  0 HT-BOFF !
    HT-START
;

\ M_P3DOS leaves in MMU7 a page of its own choice: put ours back.
\ To be given before NO-HTTP too, or the pages stay taken.
: HTTP-FREE  ( -- )
    MMU7@ >R  HT-CLEAR  R> MMU7!
;

\ _________________________________________________________

\ What HTTP-POST sends after the headers; HT-BODYN is 0 for HTTP-GET
VARIABLE HT-BODY
VARIABLE HT-BODYN

\ The headers, then the body from where it is, without a copy. By now
\ M_P3DOS has changed MMU7: put back the page of the caller, or a body
\ in the heap (S") would be read from the wrong one.
: HT-SEND  ( -- r )
    HT-REQ HT-LEN @ TCP-SEND
    DUP 0= IF
        DROP  HT-MMU @ MMU7!
        HT-BODY @ HT-BODYN @ TCP-SEND
    THEN
;

\ Open, send, receive, close: 0, or the outcome that stopped it
: HT-ASK  ( -- r )
    HT-HOST @ HT-HOSTN @ HT-PORT @ TCP-OPEN
    ?DUP 0= IF
        HT-SEND
        DUP 0= IF HT-RECV HTTP-END ! THEN
        TCP-CLOSE
    THEN
;

\ _________________________________________________________

\ Length of the body, as received. It is 0 0 after a failure.
: HTTP-LENGTH  ( -- d )
    HT-FULL @ HT-BPG @ -  8192 UM*
    HT-LAST @ HT-BOFF @ -  S>D  D+
;

\ Copy the next n bytes of the body to a, n less than 32768, a below
\ $E000: from there on MMU7 shows the body. n2 is less than n only at
\ the end, and then 0.
: HTTP-READ  ( a n -- n2 )
    MMU7@ HT-MMU !
    DUP >R
    BEGIN
        DUP HT-AVAIL MIN  DUP               \ a n m m
    WHILE
        >R
        HT-PG @ HT-MAP
        OVER $E000 HT-OFF @ + SWAP R@ CMOVE
        R@ HT-OFF +!
        R@ -  SWAP R> +  SWAP               \ a+m n-m
    REPEAT
    DROP SWAP DROP  R> SWAP -
    HT-MMU @ MMU7!
;

\ Does the line begin with the name in HT-REQ and a colon? Upper and
\ lower case are the same in the names of the headers.
: HT-NAME?  ( -- f )
    HT-LINEN @ HT-LEN @ >
    IF
        HT-LINE HT-LEN @ + C@ [CHAR] : =
        HT-LEN @ 0 ?DO
            HT-LINE I + C@ UPPER  HT-REQ I + C@ UPPER  =  AND
        LOOP
    ELSE 0
    THEN
;

\ The value of a header. It stays good until the next use of these
\ words. HTTP-READ starts again from the beginning of the body.
: HTTP-FIELD  ( a n -- a2 n2 1 | 0 )
    0 HT-LEN !  HT-ADD                  \ the name may be in MMU7
    MMU7@ >R
    HT-START  HT-GETLINE DROP           \ the status line
    BEGIN
        HT-PAGES @ IF HT-GETLINE ELSE 0 THEN
        IF HT-LINEN @ ELSE 0 THEN       \ the empty line ends them
        IF HT-NAME? IF 1 1 ELSE 0 THEN  ELSE 0 1 THEN
    UNTIL
    HTTP-REWIND
    R> MMU7!
    IF
        HT-LEN @ 1+                     \ past the name and the colon
        BEGIN
            DUP HT-LINEN @ < IF DUP HT-LINE + C@ BL = ELSE 0 THEN
        WHILE
            1+                          \ past the blanks
        REPEAT
        HT-LINE OVER +  SWAP HT-LINEN @ SWAP -  1
    ELSE 0
    THEN
;

\ _________________________________________________________

\ The number at the start of a text, whatever BASE is. A double: a body
\ can be longer than 64K.
: HT-DIGITS  ( a n -- ud )
    0 0 2SWAP
    OVER + SWAP ?DO                     \ lo hi
        I C@ [CHAR] 0 -  DUP 10 U<
        IF
            >R  10 * SWAP 10 UM* ROT +  \ ten times: 10*hi goes on
            R> 0 D+                     \ top of what 10*lo carries
        ELSE DROP LEAVE
        THEN
    LOOP
;

\ Did all the body come? The end of the connection alone does not tell:
\ on 2026-12-29 CSpect lost a whole body, and then said nothing wrong.
\ If the server gave Content-Length, that decides, even after a silence:
\ some servers do not close. Without it HTTP-END stays as it is; and so
\ when it is 1, no more room.
: HT-WHOLE  ( -- )
    HTTP-END @ 1 = 0= IF
        HT-SIZEF COUNT 2 -              \ without the colon and blank
        HTTP-FIELD IF
            HT-DIGITS HTTP-LENGTH       \ lo1 hi1 lo2 hi2
            ROT =  >R = R> AND
            IF 0 ELSE -1 THEN  HTTP-END !
        THEN
    THEN
;

: (HT-RUN)  ( -- status )
    HT-CLEAR                            \ the last answer
    HT-LONG @ IF 5
    ELSE
        HT-TAKE
        HT-PAGES @ 0= IF 6
        ELSE
            HT-ASK ?DUP 0= IF
                HT-FULL @ 1+ HT-TRIM    \ keep only the pages used
                HT-PARSE
                DUP 99 > IF HT-WHOLE THEN
            THEN
        THEN
    THEN
    DUP 100 < IF HT-CLEAR THEN
;

: HT-RUN  ( -- status )
    0 HTTP-END !
    MMU7@ DUP HT-MMU !  >R  (HT-RUN)  R> MMU7!
;

: HTTP-GET  ( host-a host-n path-a path-n port -- status )
    HT-GET HT-HEAD  HT-TAIL
    0 HT-BODYN !
    HT-RUN
;

\ body-n is less than 32768. The server needs Content-Length to know
\ where the body ends: the connection stays open for the answer.
: HTTP-POST  ( body-a body-n host-a host-n path-a path-n port -- status )
    HT-POST HT-HEAD                         \ body-a body-n
    HT-TYPEF COUNT HT-ADD  HT-TYPE COUNT HT-ADD  HT-EOL
    HT-SIZEF COUNT HT-ADD  DUP HT-NUMBER         HT-EOL
    HT-TAIL
    HT-BODYN !  HT-BODY !
    HT-RUN
;

\ _________________________________________________________
\
\ The body to a file. Only now, when all has come: an SD card can take
\ longer over a write than the 44 ms the UART holds, and the ESP would
\ not wait. NextZXOS dot command .http does the same.
VARIABLE HT-FH

\ Copy the body to the file HT-FH through the 512 bytes at a, below
\ $E000: M_P3DOS and the file calls are free to change MMU7, where the
\ body is. f is 0 if every byte was written; a full card may give no
\ error and just write less, hence the comparison of the counts.
: HT-WRITE  ( a -- f )
    0
    BEGIN
        DROP
        DUP 512 HTTP-READ  DUP              \ a n n
        IF
            2DUP HT-FH @ F_WRITE            \ a n m f
            -ROT - OR  DUP                  \ a e e    stop if not 0
        ELSE 1                              \ a 0 1    the end
        THEN
    UNTIL
    SWAP DROP
;

\ Write the whole body to the file named a n, replacing it if it is
\ there. The outcome:
\     0 done   1 the file cannot be created   2 not all was written
\     3 there is no answer to save: the file is not touched
\ An error page (404) is a body too: look at the status before.
: HTTP-SAVE  ( a n -- r )
    MMU7@ >R
    \ F_OPEN wants the name ended by a zero; HT-REQ is free by now
    0 HT-LEN !  0 HT-LONG !  HT-ADD  0 HT-CHAR
    HT-PAGES @ 0= IF 3
    ELSE HT-LONG @ IF 1
    ELSE
        \ $0E = write ($02) + create, or empty the one there ($0C).
        \ PAD stands for the header of 8 bytes, not used without $40
        HT-REQ PAD $0E F_OPEN               \ fh f
        IF DROP 1
        ELSE
            HT-FH !
            HTTP-REWIND
            \ block 0 does not exist: BUFFER just lends its 512 bytes
            0 BUFFER HT-WRITE
            HT-FH @ F_CLOSE OR  IF 2 ELSE 0 THEN
            HTTP-REWIND
        THEN
    THEN THEN
    R> MMU7!
;
