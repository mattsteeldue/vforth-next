( TCP connections through the ESP8266 )
\
\ Open a connection to a server, send and receive bytes of any value.
\ Phase 3 of planners/WIFI-HTTP-PLAN.md, on top of lib/ESP.f.
\
\   ESP-INIT   ( -- r )            once, before anything else
\   TCP-OPEN   ( a n port -- r )   connect to host a n, name or address
\   TCP-SEND   ( a n -- r )        send n bytes
\   TCP-RECV   ( a n ms -- n2 )    receive n bytes at most
\   TCP-CLOSE  ( -- )
\
\ r is the outcome of ESP-ASK:  0 OK  1 ERROR  2 FAIL  3 no answer
\ n2 is the count of bytes received, or
\     0   the connection is over and all has been read
\    -1   nothing arrived for ms milliseconds, or BREAK
\
\ One connection at a time. The ESP mixes received data with its own
\ messages, on one wire: read all of an answer before sending again,
\ or what arrives during TCP-SEND is taken for messages and lost.
\ _________________________________________________________

MARKER NO-TCP

NEEDS ESP
NEEDS UART-RX-BLOCK

CREATE TCP          \ NEEDS anchor

\ Data come in packets:  +IPD,<length>:<length bytes>
VARIABLE TCP-LEFT           0 TCP-LEFT !    \ bytes of the packet to read
VARIABLE TCP-ON             0 TCP-ON !      \ non-zero while connected
\ 2 in TCP-ON: connected, but maybe over, see TCP-MESSAGE. How long the
\ silence must then be, in ms, to say that it is over.
VARIABLE TCP-GRACE       1000 TCP-GRACE !

\ In the dictionary, not S": a heap string is at hand only while its
\ page is in MMU7, and here MMU7 may hold the data of the caller.
CREATE TCP-START    ," AT+CIPSTART="
CREATE TCP-TYPE     ," TCP"
CREATE TCP-CIPSEND  ," AT+CIPSEND="
CREATE TCP-SENT     ," SEND OK"
CREATE TCP-UNSENT   ," SEND FAIL"
CREATE TCP-CLOSED   ," CLOSED"
CREATE TCP-IPD      ," +IPD,"

\ _________________________________________________________
\
\ Send a n between quotes, as the ESP wants its texts
: TCP-QUOTED  ( a n -- )
    [CHAR] " UART-TX-BYTE  UART-SEND-TEXT  [CHAR] " UART-TX-BYTE
;

\ Send u in decimal, whatever BASE is
: TCP-NUMBER  ( u -- )
    BASE @ >R  DECIMAL
    0 <# #S #> UART-SEND-TEXT
    R> BASE !
;

\ AT+CIPSTART="TCP","host",port  and wait up to ten seconds: the name
\ look-up and the server are out there in the network.
: TCP-OPEN  ( a n port -- r )
    0 TCP-ON !  0 TCP-LEFT !
    UART-FLUSH
    >R
    TCP-START COUNT UART-SEND-TEXT
    TCP-TYPE COUNT TCP-QUOTED  [CHAR] , UART-TX-BYTE
    TCP-QUOTED                 [CHAR] , UART-TX-BYTE
    R> TCP-NUMBER  UART-SEND-EOL
    10000 ( ms ) ESP-RESULT
    DUP 0= IF 1 TCP-ON ! THEN
    0 ESP-LEN !                 \ (TCP-SEEK) goes on from what is there
;

\ _________________________________________________________
\
\ AT+CIPSEND takes 2048 bytes at most: longer texts go in pieces
2048 CONSTANT TCP-PIECE

\ Wait for the > that asks for the data. It is not a line: the real
\ chip sends no CR LF after it, CSpect does.
: TCP-PROMPT  ( -- f )
    BEGIN
        ESP-RX
        IF   [CHAR] > = IF 1 1 ELSE 0 THEN      \ found, or go on
        ELSE 0 1                                \ time is over
        THEN
    UNTIL
;

\ What a line says of the data just sent, or -1 for any other line.
\ The connection may also end now, with the data on their way.
: (TCP-SENT)  ( a n -- r | -1 )
    2DUP TCP-SENT ESP-IS?
    IF 2DROP 0
    ELSE
        2DUP TCP-UNSENT ESP-IS?
        IF 2DROP 2
        ELSE
            2DUP TCP-CLOSED ESP-IS?
            IF 2DROP 0 TCP-ON ! 2 ELSE (ESP-CODE) THEN
        THEN
    THEN
;

\ Send n bytes, TCP-PIECE at most
: (TCP-SEND)  ( a n -- r )
    TCP-CIPSEND COUNT UART-SEND-TEXT  DUP TCP-NUMBER  UART-SEND-EOL
    5000 ESP-RESULT
    ?DUP IF
        >R 2DROP R>
    ELSE
        TCP-PROMPT
        IF
            UART-SEND-TEXT
            10000 ESP-LEFT !
            BEGIN
                (ESP-LINE) IF (TCP-SENT) ELSE 3 THEN
                DUP 0<
            WHILE
                DROP
            REPEAT
        ELSE
            2DROP 3
        THEN
    THEN
;

VARIABLE TCP-R      \ the outcome of the last piece

\ Send n bytes, less than 32768. It stops at the first piece refused.
: TCP-SEND  ( a n -- r )
    0 TCP-R !
    BEGIN
        DUP 0>  TCP-R @ 0=  AND
    WHILE
        2DUP TCP-PIECE MIN  DUP >R          \ a n a m    R: m
        (TCP-SEND) TCP-R !
        R@ -  SWAP R> +  SWAP               \ a+m n-m
    REPEAT
    2DROP
    0 ESP-LEN !                 \ (TCP-SEEK) goes on from what is there
    TCP-R @
;

\ _________________________________________________________
\
\ ESP-BUF holds  +IPD,<digits>  and the : has just come: is it so?
: TCP-IPD?  ( -- f )
    ESP-BUF  ESP-LEN @ 5 MIN  TCP-IPD ESP-IS?
;

\ The number after  +IPD,  whatever BASE is
: TCP-LENGTH  ( -- u )
    0
    ESP-BUF ESP-LEN @ +  ESP-BUF 5 +
    ?DO
        10 *  I C@ [CHAR] 0 -  +
    LOOP
;

\ A line of messages is complete. The real chip says CLOSED when the
\ connection ends. The one of CSpect never does: it says OK after every
\ packet, the last one or not (2026-12-29, from its ESPLogFile.txt; to
\ take OK for the end lost all but the first packet). So after an OK the
\ wait is made shorter, and only silence tells that it was the last.
: TCP-MESSAGE  ( -- )
    ESP-BUF ESP-LEN @ 2DUP
    TCP-CLOSED ESP-IS?
    IF 2DROP 0 TCP-ON !
    ELSE
        ESP-OK ESP-IS?
        IF 2 TCP-ON !  ESP-LEFT @ TCP-GRACE @ MIN ESP-LEFT ! THEN
    THEN
    0 ESP-LEN !
;

\ Go through the messages up to the next packet, and leave its length
\ in TCP-LEFT. The data begin right after the : without an end of line,
\ hence byte by byte and not with ESP-LINE. If the time ends half way,
\ ESP-BUF keeps the piece, and the next call goes on from there.
: (TCP-SEEK)  ( -- 1 | 0 | -1 )
    BEGIN
        TCP-ON @ 0=
        IF 0 1                              \ over, stop
        ELSE
            ESP-RX 0=
            IF                              \ silence, stop
                TCP-ON @ 2 =
                IF 0 TCP-ON !  0 ELSE -1 THEN  1    \ after OK: over
            ELSE
                DUP [CHAR] : =  TCP-IPD? AND
                IF
                    DROP  TCP-LENGTH TCP-LEFT !
                    1 TCP-ON !              \ it was not over
                    0 ESP-LEN !  1 1        \ found, stop
                ELSE
                    DUP $0A =
                    IF DROP TCP-MESSAGE ELSE ESP-KEEP THEN
                    0                       \ go on
                THEN
            THEN
        THEN
    UNTIL
;

\ Copy n bytes to a, waiting within ESP-LEFT for those not yet arrived.
\ n2 is less than n if the time ended first.
: (TCP-FILL)  ( a n -- n2 )
    DUP >R
    BEGIN
        2DUP UART-RX-BLOCK                  \ a n got
        ROT OVER + -ROT -                   \ a+got n-got
        DUP 0>  ESP-LEFT @ 0>  AND
    WHILE
        ESP-WAIT
    REPEAT
    SWAP DROP  R> SWAP -
;

\ Receive n bytes at most, n from 1 to 32767. One packet at a time: n2
\ is often less than n, and only 0 means that there is no more. To put
\ the data in an 8K-page, map it in MMU7 before the call.
: TCP-RECV  ( a n ms -- n2 | 0 | -1 )
    ESP-LEFT !
    TCP-LEFT @ IF 1 ELSE (TCP-SEEK) THEN    \ a n k
    DUP 1 =
    IF
        DROP  TCP-LEFT @ MIN  (TCP-FILL)
        DUP NEGATE TCP-LEFT +!
        DUP 0= IF DROP -1 THEN              \ silence inside a packet
    ELSE
        >R 2DROP R>
    THEN
;

\ _________________________________________________________
\
\ Close. If the server has already done it there is nothing to do. What
\ was not read yet is lost.
: TCP-CLOSE  ( -- )
    TCP-ON @ IF ESP-CLOSE (ESP-SETUP) DROP THEN
    0 TCP-ON !  0 TCP-LEFT !
;
