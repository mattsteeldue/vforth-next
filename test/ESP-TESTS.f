\
\ ESP-TESTS.f
\
\ Tests for lib/ESP.f: lines, outcomes and time-outs of AT commands.
\
\ Needs an ESP: the real Next, or CSpect without UARTReplacement.dll in
\ its directory. No Internet access is needed. What a real chip does not
\ do at will (FAIL, silence) is tried by emu/test_esp.py, on the headless
\ emulator, against an ESP made of Python.
\

NEEDS ESP
NEEDS S"

MARKER TESTING-TASK

NEEDS TESTING

DECIMAL                         \ lib/testing.f leaves BASE in HEX

\ the lines and commands, compiled: S" keeps them in the heap
: K-OK     S" OK" (ESP-CODE) ;
: K-ERROR  S" ERROR" (ESP-CODE) ;
: K-FAIL   S" FAIL" (ESP-CODE) ;
: K-SEND   S" SEND OK" (ESP-CODE) ;
: K-LONG   S" OKAY" (ESP-CODE) ;
: K-EMPTY  PAD 0 (ESP-CODE) ;

: L-AT     S" AT" 1000 ESP-ASK ;
: L-GMR    S" AT+GMR" 1000 ESP-ASK ;
: L-BAD    S" AT+PIPPO" 1000 ESP-ASK ;

\ send AT+GMR and count the lines up to OK, that one included
: L-LINES ( -- n )
    UART-FLUSH S" AT+GMR" UART-SEND-TEXT UART-SEND-EOL
    0
    BEGIN
        1+
        1000 ESP-LINE IF (ESP-CODE) ELSE 3 THEN
        0< 0=
    UNTIL ;

TESTING \ what a line means

T{ K-OK K-ERROR K-FAIL -> 0 1 2 }T
T{ K-SEND K-LONG K-EMPTY -> -1 -1 -1 }T

TESTING \ the chip is ready

T{ ESP-INIT -> 0 }T
T{ L-AT -> 0 }T
T{ L-GMR -> 0 }T
T{ L-LINES 1 > 0= -> 0 }T       \ the version comes before OK

TESTING \ nobody talks: the time ends

T{ UART-FLUSH 50 ESP-LINE -> 0 }T
T{ 50 ESP-RESULT -> 3 }T

\ Last on purpose: the ESP emulated by CSpect does not say ERROR to an
\ unknown command, it says nothing, and does not answer the next AT
\ either (ESPLogFile.txt, 2026-12-26). There these two tests fail; on
\ the real Next they must pass.
TESTING \ a command that does not exist

T{ L-BAD -> 1 }T
T{ L-AT -> 0 }T                 \ and all is well afterwards

CR .( ESP-TESTS done ) CR
