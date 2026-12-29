( ESP8266 WiFi chip library )
\
\ Talk to the ESP8266 WiFi chip of the Next through its UART, using the
\ text "AT" command set of its firmware. Phases 1 and 2 of
\ planners/WIFI-HTTP-PLAN.md: talk to the chip by hand, and from a
\ program, which needs to know how each command went.
\
\   ESP              terminal: type AT commands, see the replies,
\                    BREAK to leave. Use CAPS LOCK: AT is uppercase.
\   ESP" AT+GMR"     send one command line and show the reply
\   ESP-REPLY        show what else arrived (slow replies)
\
\   ESP-INIT ( -- r )           select the chip and make it ready
\   ESP-ASK  ( a n ms -- r )    send a command and wait for its outcome
\   ESP-LINE ( ms -- a n 1 | 0 ) read one line of a reply
\
\ The outcome r:  0 OK   1 ERROR   2 FAIL   3 no answer in time
\
\ ESP-INIT (or ESP) must come first: it selects the ESP UART, sets
\ 115200 baud and the CPU at 28 MHz, which is left on afterwards.
\
\ On CSpect the chip is emulated and reaches the Internet through the
\ PC, but only if UARTReplacement.dll is not in CSpect's directory
\ (2026-12-26); MAME and the headless emulator have no ESP.
\
\ The ESP is assumed to be already joined to a WiFi network (it keeps
\ it in its own flash memory): check with  ESP" AT+CWJAP?"
\ _________________________________________________________

MARKER NO-ESP

NEEDS UART          \ the common UART primitives

\ _________________________________________________________
\
\ Select the ESP UART and set Baudrate d, e.g.  #115.200 ESP-SELECT
\ $153B bit 6 = 0 selects the ESP; a second write with bit 4 set
\ clears bits 16:14 of the 17-bit prescaler, then the 14 lower bits
\ are set by UART-SET-BAUDRATE.
: ESP-SELECT  ( d -- )
    \ go max speed (28 MHz), the UART is faster than Forth at 3.5 MHz
    3 7 REG!
    \ select the ESP UART
    $00 UART-CT-PORT P!
    $10 UART-CT-PORT P!
    \ 8-bit frame, no parity, one stop bit, no hardware flow-control:
    \ the ESP honours flow-control only on issue 4 boards
    $18 UART-FW-PORT P!
    UART-SET-BAUDRATE
    \ AT commands end with CR LF
    1 UART-CRLF !
    2 ms
    UART-FLUSH
;

\ _________________________________________________________
\
\ Read what the ESP sends until it keeps quiet, and show it.
\ The reply lands in UART-BUFF, at $E000 with 8K-page 1 in MMU7,
\ then the page previously in MMU7 is restored.
: ESP-REPLY  ( -- )
    MMU7@ >R  1 MMU7!
    \ @ matters: without it (until 2026-12-26) the limit was the
    \ address of the variable, well over 8192, and a longer burst
    \ would run past $FFFF into $0000 and on (found by reading)
    UART-BUFF UART-CHUNK-LEN @ UART-RX-BURST
    UART-BUFF SWAP CHUNK-EMIT
    R> MMU7!
;

\ _________________________________________________________
\
\ Send one command line, without CR LF, and show the reply
: ESP-CMD  ( a n -- )
    0 UART-ESCAPE-STATUS !
    UART-SEND-TEXT UART-SEND-EOL
    ESP-REPLY
;

\ _________________________________________________________
\
\ Interpret only:  ESP" AT+CIFSR"
: ESP"  ( -- )
    [CHAR] " WORD COUNT ESP-CMD
;

\ _________________________________________________________
\
\ How long the next bytes may still be waited for, in ms. It goes down
\ only while nothing arrives, so it is the silence allowed to a whole
\ reply, however many bytes and lines the reply is made of.
VARIABLE ESP-LEFT           0 ESP-LEFT !

\ Let one ms of it go. BREAK ends the wait too, or a silent chip would
\ hold the machine for the whole time.
: ESP-WAIT  ( -- )
    1 MS  -1 ESP-LEFT +!
    ?TERMINAL IF 0 ESP-LEFT ! THEN
;

\ One byte, waiting within ESP-LEFT. UART-RX-TIMEOUT cannot tell a byte
\ $00 from no byte at all: here a flag does.
: ESP-RX  ( -- c 1 | 0 )
    BEGIN
        ?UART-BYTE-READY 0=  ESP-LEFT @ 0>  AND
    WHILE
        ESP-WAIT
    REPEAT
    ?UART-BYTE-READY DUP IF DROP UART-RX-BYTE 1 THEN
;

\ _________________________________________________________
\
\ The line being read. It is in the dictionary and not at UART-BUFF, so
\ it can be used whatever 8K-page is in MMU7. The answers to AT commands
\ are short; of a longer line only the first 80 characters are kept.
#80 CONSTANT ESP-MAX
CREATE ESP-BUF              ESP-MAX ALLOT
VARIABLE ESP-LEN            0 ESP-LEN !

\ Add c to the line. CR is dropped wherever it is: with the echo on, the
\ ESP sends a command back as  AT CR CR LF .
: ESP-KEEP  ( c -- )
    DUP $0D =  ESP-LEN @ ESP-MAX <  0=  OR
    IF   DROP
    ELSE ESP-BUF ESP-LEN @ + C!  1 ESP-LEN +!
    THEN
;

\ One line, within what is left of ESP-LEFT. LF ends it. If the time
\ ends first the piece already read is lost.
: (ESP-LINE)  ( -- a n 1 | 0 )
    0 ESP-LEN !
    BEGIN
        ESP-RX
        IF
            DUP $0A =
            IF DROP 1 1             \ found, stop
            ELSE ESP-KEEP 0         \ go on
            THEN
        ELSE
            0 1                     \ not found, stop
        THEN
    UNTIL
    DUP IF DROP  ESP-BUF ESP-LEN @ 1  THEN
;

\ Read one line, waiting at most ms for what is missing. The text stays
\ good until the next line is read; an empty line has n = 0.
: ESP-LINE  ( ms -- a n 1 | 0 )
    ESP-LEFT !  (ESP-LINE)
;

\ _________________________________________________________
\
\ The three lines that end the answer to a command. In the dictionary,
\ not S": a heap string is at hand only while its page is in MMU7.
CREATE ESP-OK     ," OK"
CREATE ESP-ERROR  ," ERROR"
CREATE ESP-FAIL   ," FAIL"

\ Is the line a n the counted string at s? The whole line must match:
\ SEND OK, said after sending data, is not the OK of a command.
: ESP-IS?  ( a n s -- f )
    COUNT COMPARE 0=
;

\ The outcome a line stands for, or -1 for any other line
: (ESP-CODE)  ( a n -- r | -1 )
    2DUP ESP-OK ESP-IS?
    IF 2DROP 0
    ELSE
        2DUP ESP-ERROR ESP-IS?
        IF 2DROP 1
        ELSE
            ESP-FAIL ESP-IS? IF 2 ELSE -1 THEN
        THEN
    THEN
;

\ Read lines until one says how the command went, throwing away the
\ others. ms is the silence allowed in all, not for each line.
: ESP-RESULT  ( ms -- r )
    ESP-LEFT !
    BEGIN
        (ESP-LINE) IF (ESP-CODE) ELSE 3 THEN
        DUP 0<
    WHILE
        DROP
    REPEAT
;

\ Send the command a n, without CR LF, and wait for its outcome. What
\ was still unread is discarded first: the late OK of an earlier
\ command would be taken for the answer to this one.
: ESP-ASK  ( a n ms -- r )
    >R
    UART-FLUSH  UART-SEND-TEXT  UART-SEND-EOL
    R> ESP-RESULT
;

\ _________________________________________________________
\
\ The silence ESP-INIT allows to each of its commands, in ms. They are
\ answered at once: a second is there for a chip still busy.
VARIABLE ESP-PATIENCE       1000 ESP-PATIENCE !

CREATE ESP-ATE0   ," ATE0"
CREATE ESP-CLOSE  ," AT+CIPCLOSE"
CREATE ESP-MUX0   ," AT+CIPMUX=0"

: (ESP-SETUP)  ( s -- r )
    COUNT ESP-PATIENCE @ ESP-ASK
;

\ Select the ESP and make it ready for a program: no echo of commands,
\ no connection left open, one connection at a time (so that CIPSEND
\ and +IPD carry no connection number). r is not 0 if it is not ready.
: ESP-INIT  ( -- r )
    #115.200 ESP-SELECT
    \ twice: the first one may end a command left half typed in the
    \ chip, and be refused together with it
    ESP-ATE0 (ESP-SETUP)
    DUP IF DROP  ESP-ATE0 (ESP-SETUP)  THEN
    DUP 0=
    IF
        \ ERROR here only means that nothing was open. It must come
        \ before CIPMUX, which is refused during a connection
        ESP-CLOSE (ESP-SETUP) DROP
        DROP ESP-MUX0 (ESP-SETUP)
    THEN
;

\ _________________________________________________________
\
\ Terminal on the ESP. Not through ESP-INIT: that would close the
\ connection and turn off the echo asked for with  ESP" ATE1"
: ESP  ( -- )
    #115.200 ESP-SELECT
    MMU7@ >R
    TERM
    R> MMU7!
;
