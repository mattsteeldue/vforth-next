\
\ TCP-TESTS.f
\
\ Tests for lib/TCP.f: the page of http://example.com into an 8K-page.
\
\ Needs an ESP with Internet access: the real Next, or CSpect without
\ UARTReplacement.dll in its directory. What a server does not do at
\ will (bytes above $7F, packets cut anywhere, silence) is tried by
\ emu/test_tcp.py, on the headless emulator, against a fake ESP.
\

NEEDS TCP

MARKER TESTING-TASK

NEEDS TESTING

DECIMAL                         \ lib/testing.f leaves BASE in HEX

\ In the dictionary, not S": MMU7 holds the received page here
CREATE T-HOST  ," example.com"
CREATE T-BAD   ," nowhere.invalid"
CREATE T-GET   ," GET / HTTP/1.0"
CREATE T-FIELD ," Host: example.com"
CREATE T-HTTP  ," HTTP/1.1 200 OK"
CREATE T-HTML  ," </html>"

\ The request: two lines and an empty one, 6 bytes of CR LF in all
CREATE T-REQ   60 ALLOT
VARIABLE T-LEN

: T-ADD ( a n -- )  T-REQ T-LEN @ + SWAP DUP T-LEN +! CMOVE ;
: T-EOL ( -- )  $0A0D SP@ 2 T-ADD DROP ;    \ CR first, little-endian
: T-MAKE ( -- )
    0 T-LEN !
    T-GET COUNT T-ADD T-EOL  T-FIELD COUNT T-ADD T-EOL  T-EOL ;

VARIABLE T-GOT
VARIABLE T-PACK                 \ how many times TCP-RECV gave something

\ Receive all in 8K-page 1, at $E000. Leaves 0, or -1 after 5 s of silence
: T-ALL ( -- n )
    0 T-GOT !  0 T-PACK !
    BEGIN
        $E000 T-GOT @ +  8192 T-GOT @ -  5000 TCP-RECV
        DUP 0>
    WHILE
        T-GOT +!  1 T-PACK +!
    REPEAT ;

\ Open, ask, receive and close, with page 1 in MMU7 all the time
: T-PAGE ( -- r1 r2 n )
    T-HOST COUNT 80 TCP-OPEN
    T-REQ T-LEN @ TCP-SEND
    T-ALL
    TCP-CLOSE ;

: T-WITH ( xt -- ... )  MMU7@ >R  1 MMU7!  EXECUTE  R> MMU7! ;

\ does the page begin and end as it should? 0 = yes, as COMPARE
\ After </html> there is one LF, to be skipped (curl, 2026-12-26).
: T-HEAD ( -- n )  $E000 T-HTTP C@ T-HTTP COUNT COMPARE ;
: T-TAIL ( -- n )
    $E000 T-GOT @ + 1- T-HTML C@ -  T-HTML C@  T-HTML COUNT COMPARE ;

T-MAKE

TESTING \ a page from the Internet

T{ ESP-INIT -> 0 }T
T{ ' T-PAGE T-WITH -> 0 0 0 }T
T{ ' T-HEAD T-WITH -> 0 }T
T{ ' T-TAIL T-WITH -> 0 }T

CR T-GOT @ . .( bytes in ) T-PACK @ . .( reads )

TESTING \ again, on the same chip

T{ ' T-PAGE T-WITH -> 0 0 0 }T
T{ ' T-TAIL T-WITH -> 0 }T

TESTING \ after the end there is nothing

T{ PAD 10 50 TCP-RECV -> 0 }T

\ Last on purpose. CSpect fails here: its ESP says CONNECT and OK even
\ for a name that nobody can resolve (ESPLogFile.txt, 2026-12-26).
TESTING \ a host that does not exist

T{ T-BAD COUNT 80 TCP-OPEN 0= -> 0 }T

CR .( TCP-TESTS done ) CR
