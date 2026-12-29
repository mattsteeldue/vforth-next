\
\ esp-get.f
\
\ A web request by hand, too quick for fingers: a server closes the
\ connection when the request does not come within a few seconds (real
\ Next, 2026-12-25, typing in the terminal ESP: CLOSED before the end).
\
\   INCLUDE DEMO/ESP-GET.F
\   ESP-HEAD      ask example.com for the headers only
\   ESP-GET       ask for the whole page
\
\ The Next must be already joined to a WiFi network.
\ _________________________________________________________

NEEDS ESP
NEEDS MS

DECIMAL

\ The replies come when they like: the network, not the ESP, sets the
\ pace. UART-RX-BURST gives up too early for that, so wait up to n ms
\ for the first byte, then let ESP-REPLY read and show the rest.
: EG-REPLY  ( n -- )
    0 ?DO
        ?UART-BYTE-READY IF LEAVE THEN
        1 MS
    LOOP
    ESP-REPLY
;

\ The texts stay in the dictionary, not in the heap as S" would put
\ them: a heap string is at hand only while its 8K page is in MMU7, and
\ here the request must survive ESP-REPLY and the texts sent before it.
CREATE EG-START  ," AT+CIPSTART="
CREATE EG-TCP    ," TCP"
CREATE EG-SITE   ," example.com"
CREATE EG-PORT   ," ,80"
CREATE EG-SEND   ," AT+CIPSEND="
CREATE EG-HOST   ," Host: "
CREATE EG-HEAD   ," HEAD / HTTP/1.0"
CREATE EG-PAGE   ," GET / HTTP/1.0"

\ Send the counted string at a
: EG-TEXT  ( a -- )  COUNT UART-SEND-TEXT ;

\ A quote cannot stand inside ," ... " : send it as a character
: EG-QUOTED  ( a -- )
    [CHAR] " UART-TX-BYTE  EG-TEXT  [CHAR] " UART-TX-BYTE
;

\ Send u in decimal, whatever BASE is
: EG-NUMBER  ( u -- )
    BASE @ >R  DECIMAL
    0 <# #S #> UART-SEND-TEXT
    R> BASE !
;

\ AT+CIPSTART="TCP","example.com",80
: EG-OPEN  ( -- )
    EG-START EG-TEXT
    EG-TCP EG-QUOTED  [CHAR] , UART-TX-BYTE  EG-SITE EG-QUOTED
    EG-PORT EG-TEXT  UART-SEND-EOL
    5000 EG-REPLY               \ name look-up and connection
;

\ Send the request line at a, the Host line and the empty line that
\ ends a request. AT+CIPSEND wants the exact count of bytes beforehand:
\ each of the three ends of line is CR LF, two bytes, hence 6.
: EG-REQUEST  ( a -- )
    EG-SEND EG-TEXT
    DUP C@  EG-HOST C@ +  EG-SITE C@ +  6 +  EG-NUMBER
    UART-SEND-EOL
    1000 EG-REPLY               \ OK and the prompt >
    EG-TEXT UART-SEND-EOL
    EG-HOST EG-TEXT  EG-SITE EG-TEXT  UART-SEND-EOL
    UART-SEND-EOL
    \ SEND OK, +IPD,n: with the answer, CLOSED: each in its own time
    4 0 DO  2000 EG-REPLY  LOOP
;

: EG-RUN  ( a -- )
    ESP-INIT                    \ no echo, one connection, none open
    IF
        DROP ." The ESP does not answer" CR
    ELSE
        EG-OPEN
        EG-REQUEST
    THEN
;

: ESP-HEAD  ( -- )  EG-HEAD EG-RUN ;
: ESP-GET   ( -- )  EG-PAGE EG-RUN ;
