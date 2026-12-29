\
\ TCP-BIG.f
\
\ An answer of many packets for lib/TCP.f, checked byte by byte. On the
\ PC run util/tcp-test-server.py, with --lan for the real Next. Then:
\
\   INCLUDE TEST/TCP-BIG.F
\   HOST" localhost"      CSpect; for the Next, the address of the PC
\                         (127.0.0.1 hangs CSpect: see the server)
\   7 BIG                 bytes of 7 bits: the ESP of CSpect has no more
\   8 BIG                 all the values, on the real Next
\
\ It must say:  8000 received, end 0, 0 wrong
\

NEEDS TCP

MARKER NO-BIG

DECIMAL

8000 CONSTANT B-SIZE            \ it must fit in one 8K-page
8765 CONSTANT B-PORT
CREATE B-HOST  32 ALLOT         \ a counted string
CREATE B-COUNT ,"  8000"        \ after the 7 or the 8, sent as a digit
CREATE B-EOL   $0A C,

VARIABLE B-BITS
VARIABLE B-GOT
VARIABLE B-PACK
VARIABLE B-BAD
VARIABLE B-FIRST                \ where the first wrong byte is

: HOST"  ( -- )  [CHAR] " WORD  DUP C@ 1+ 32 MIN  B-HOST SWAP CMOVE ;

\ The request goes in three sends, to try them too: "8", " 8000", LF
: B-ASK  ( -- r )
    B-BITS @ [CHAR] 0 + PAD C!  PAD 1 TCP-SEND
    B-COUNT COUNT TCP-SEND OR
    B-EOL 1 TCP-SEND OR ;

\ Nothing slow in this loop: the ESP does not wait, and the UART holds
\ 512 bytes, 44 ms. Hence first receive all, then check.
: B-ALL  ( -- n )
    0 B-GOT !  0 B-PACK !
    BEGIN
        $E000 B-GOT @ +  8192 B-GOT @ -  5000 TCP-RECV
        DUP 0>
    WHILE
        B-GOT +!  1 B-PACK +!
    REPEAT ;

\ The byte i as util/tcp-test-server.py makes it
: B-BYTE  ( i -- c )
    DUP 7 *  SWAP 8 RSHIFT +
    B-BITS @ 7 = IF 127 ELSE 255 THEN AND ;

: B-CHECK  ( -- )
    0 B-BAD !
    B-GOT @ 0 ?DO
        $E000 I + C@  I B-BYTE -
        IF
            B-BAD @ 0= IF I B-FIRST ! THEN
            1 B-BAD +!
        THEN
    LOOP ;

: B-REPORT  ( n -- )
    CR B-GOT @ U. ." received, end " .
    ." , " B-BAD @ U. ." wrong, " B-PACK @ U. ." reads" CR
    B-BAD @ IF ." first wrong at " B-FIRST @ U. CR THEN ;

: B-RUN  ( -- )
    ESP-INIT ?DUP IF ." ESP-INIT " . ELSE
    B-HOST COUNT B-PORT TCP-OPEN ?DUP IF ." TCP-OPEN " . ELSE
    B-ASK ?DUP IF ." TCP-SEND " . ELSE
        B-ALL B-CHECK B-REPORT
    THEN THEN THEN
    TCP-CLOSE ;

\ 8K-page 1 stays in MMU7 all the time
: BIG  ( 7 | 8 -- )  B-BITS !  MMU7@ >R  1 MMU7!  B-RUN  R> MMU7! ;
