\
\ 075-web-requests.f
\ The Internet from vForth: talking to the WiFi chip of the Next, asking
\ a web server for a page, reading its headers and its body, keeping it
\ in a file, showing a SCREEN$ that comes from your own PC, and sending
\ data back.  The work is done by three libraries, one on top of the
\ other: ESP, TCP and HTTP.
\
\ vForth-specific notes:
\   - It needs the real Next with its WiFi set up (from NextZXOS), or
\     CSpect without UARTReplacement.dll in its directory.  MAME and the
\     headless emulator have no WiFi chip.
\   - Only http:// pages.  Most sites today want https://, which is
\     encrypted: too much for this chip and for this library.
\   - The CPU is set to 28 MHz by ESP-INIT and left there: at 3.5 MHz
\     Forth cannot keep up with the chip.
\
\ no Brodie counterpart (ZX Spectrum Next extension)
\ Reference: sec.3.17
\
\ Load from a clean session:
\   NEEDS TUTORIAL
\   075 TUTORIAL
\ To unload and reload interactively:
\   NEWTASK 075 TUTORIAL
\
\ Run it with:  DEMO
\

MARKER NEWTASK

CR
.( --- Tutorial 075: web requests loaded. ) CR
.(     Type NEWTASK to unload.            ) CR

NEEDS HTTP
NEEDS LAYER0
NEEDS LAYER12

\ =========================================================================
\ 1. By hand: the chip understands text
\ =========================================================================
\
\ WiFi is not in the Z80 nor in NextZXOS: it is in a small computer of
\ its own, the ESP8266, at the other end of a serial line (a UART,
\ tutorial 047).  It is given orders with lines of text that begin with
\ AT, in capital letters, and it answers with lines of text, the last
\ of which is OK or ERROR.  At the prompt, one line at a time:
\
\   ESP-INIT .          => 0      the chip is ready (3: no answer)
\   ESP" AT+GMR"        the version of its program
\   ESP" AT+CWJAP?"     the WiFi network it has joined
\   ESP" AT+CIFSR"      the address of the Next on that network
\
\ If AT+CWJAP? shows no network, set up the WiFi from NextZXOS first:
\ the chip then remembers it, also after a power off.
\
\ ESP" is for the prompt.  In a program use ESP-ASK, which waits for the
\ last line and turns it into a number, 0 for OK:

CREATE JOIN-ASK  ," AT+CWJAP?"

: CHIP?  ( -- f )               \ true when the chip answers OK
    JOIN-ASK COUNT 2000 ESP-ASK 0= ;

\ =========================================================================
\ 2. Texts that stay at hand
\ =========================================================================
\
\ The words below want addresses and lengths: a host, a path.  Here they
\ are made with CREATE and ," and not with S".  A string of S" lives in
\ the heap, visible only while its 8K page is in MMU7: with two or three
\ of them on the stack at once, nothing promises that all are in the
\ same page.  What CREATE makes is in main memory, always visible.
\ COUNT turns it into address and length.

CREATE SITE       ," example.com"
CREATE HOME-PAGE  ," /"
CREATE NO-PAGE    ," /no-such-page"

\ =========================================================================
\ 3. Asking for a page
\ =========================================================================
\
\   HTTP-GET  ( host-a host-n path-a path-n port -- status )
\
\ "http://example.com/" is made of a host, example.com, and a path, / .
\ Never leave the path out: the home page is a single slash.  The port
\ is 80 for every web server that does not say otherwise.

: FETCH  ( path -- status )
    >R  SITE COUNT  R> COUNT  80 HTTP-GET ;

\   HOME-PAGE FETCH .           => 200
\   NO-PAGE FETCH .             => 404
\
\ From 100 up, status is the word of the server: 200 is "here it is",
\ 404 "there is no such page".  Below 100 the server said nothing, and
\ the number is of the library: 1 to 3 no connection, 4 the answer is
\ not HTTP, 5 host and path too long, 6 no memory.
\
\ A 404 brings a page too, the one that says so.  And a line can fall
\ half way: HTTP-END holds 0 only if the answer is whole.  Hence the
\ question to ask before using what came:

: GOOD?  ( status -- f )  200 =  HTTP-END @ 0=  AND ;

\ =========================================================================
\ 4. The headers: what the server says of the page
\ =========================================================================
\
\ Before the page come some lines such as "Content-Type: text/html".
\ HTTP-FIELD looks for one by name, in upper or lower case; it leaves
\ the text and 1, or only 0 when there is no such line.  A flag that
\ says how many items lie below it is common in Forth: test it first.

CREATE KIND  ," Content-Type"

: .KIND  ( -- )
    KIND COUNT HTTP-FIELD
    IF TYPE ELSE ." unknown type" THEN ;

\ HTTP-LENGTH is a double number: a file can be longer than 64K.

: .ANSWER  ( status -- )
    CR ." Status " DUP .
    99 > IF .KIND SPACE HTTP-LENGTH D. ." bytes" THEN
    HTTP-END @ IF ." , not whole" THEN CR ;

\   HOME-PAGE FETCH .ANSWER     => Status 200 text/html 577 bytes
\                                  (the length may change with time)

\ =========================================================================
\ 5. The body, a piece at a time
\ =========================================================================
\
\ The answer is not in the dictionary but in 8K pages given by NextZXOS,
\ up to HTTP-MAX of them (8, that is 64K).  HTTP-READ copies the next
\ bytes where you want them, below $E000, and says how many they were:
\ 0 means the end.  It is the way F_READ reads a file.

64 CONSTANT /PIECE
CREATE PIECE  /PIECE ALLOT

\ Text files of other systems end a line with LF, or with CR LF.  Any
\ other code below 32 would be an order to the Next screen: a dot.

: .CHAR  ( c -- )
    DUP $0A = IF DROP CR ELSE
    DUP $0D = IF DROP ELSE
    DUP BL < OVER 126 > OR IF DROP [CHAR] . THEN EMIT
    THEN THEN ;

: .BODY  ( -- )                 \ BREAK stops it
    BEGIN
        PIECE /PIECE HTTP-READ          ( n )
        ?TERMINAL IF DROP 0 THEN
        DUP
    WHILE
        0 DO  PIECE I + C@ .CHAR  LOOP
    REPEAT
    DROP ;

\   HOME-PAGE FETCH DROP
\   .BODY                       the page, with all its <tags>
\   HTTP-REWIND
\   .BODY                       again, without asking the server

\ =========================================================================
\ 6. Keeping it in a file
\ =========================================================================
\
\ HTTP-SAVE ( a n -- r ) writes the body to a file, in place of the old
\ one if there is.  r is 0 when all is written.  It does not look at the
\ status: without GOOD? a 404 would take the place of your good copy.

CREATE PAGE-FILE  ," page.htm"

: KEEP-PAGE  ( status -- )
    GOOD?
    IF
        PAGE-FILE COUNT HTTP-SAVE
        ?DUP IF ." File error " . ELSE ." Saved." THEN
    ELSE ." Nothing worth saving."
    THEN CR ;

\   HOME-PAGE FETCH KEEP-PAGE   => Saved.
\
\ Why not write while the bytes come in?  The chip does not wait, and
\ the serial line holds 512 bytes, 44 thousandths of a second: an SD
\ card may take longer over one write.  First receive, then write.

\ =========================================================================
\ 7. A picture from your PC
\ =========================================================================
\
\ Any PC can be a web server.  With Python on it, open a terminal in a
\ directory that holds a SCREEN$ of 6912 bytes, named picture.scr, and:
\
\   python -m http.server 8000
\
\ Then tell vForth the address of the PC on your network (the name
\ localhost for CSpect, on the same PC):
\
\   PC" 192.168.1.5"
\   SHOW-PICTURE                a key goes back to the text
\
\ On CSpect bytes above 127 lose a bit, so the picture is damaged; and
\ the body may not come at all, because that server sends it apart from
\ the headers.  Both are limits of its emulated chip, not of the Next.

CREATE PC       40 ALLOT        \ a counted string
CREATE PICTURE  ," /picture.scr"
8000 CONSTANT PC-PORT

: PC"  ( -- )
    [CHAR] " WORD  DUP C@ 1+ 40 MIN  PC SWAP CMOVE ;

PC" localhost"

\ Is it as long as a SCREEN$?  The high cell must be 0, the low 6912.

: SCREEN$?  ( -- f )  HTTP-LENGTH 0=  SWAP 6912 =  AND ;

\ The screen of LAYER0 begins at $4000, in the same order as the file:
\ HTTP-READ can write straight there, and nothing else is needed.

: SHOW-PICTURE  ( -- )
    PC COUNT PICTURE COUNT PC-PORT HTTP-GET     ( status )
    DUP GOOD? SCREEN$? AND
    IF
        DROP  LAYER0
        $4000 6912 HTTP-READ DROP
        KEY DROP
        LAYER12  17 EMITC 1 EMITC  CLS          \ blue paper again
    ELSE .ANSWER ." Not a SCREEN$." CR
    THEN
    HTTP-FREE ;

\ =========================================================================
\ 8. Sending data
\ =========================================================================
\
\ HTTP-POST takes what HTTP-GET takes, with address and length of the
\ data below it.  Unless HTTP-TYPE says otherwise the server is told
\ that they are those of a web form:  name=value&name2=value2 .  Here a
\ score is put together in FORM, a counted string that grows:

CREATE FORM     64 ALLOT
CREATE PLAYER   ," name=Ann&score="
CREATE SCORES   ," /scores"

: +FORM  ( a n -- )
    FORM COUNT +  SWAP DUP >R CMOVE     \ after what is there
    R> FORM C@ +  FORM C! ;

: MAKE-FORM  ( score -- )
    0 FORM C!
    PLAYER COUNT +FORM
    0 <# #S #> +FORM ;

: SEND-SCORE  ( score -- status )
    MAKE-FORM
    FORM COUNT  PC COUNT  SCORES COUNT  PC-PORT  HTTP-POST ;

\   1200 MAKE-FORM
\   FORM COUNT TYPE             => name=Ann&score=1200
\   1200 SEND-SCORE .           => 501
\
\ 501 is the right answer: the small server of Python only gives files,
\ and it says it does not know how to receive.  A table of the scores
\ wants a program on the PC, a dozen lines of Python; from vForth
\ nothing changes.

\ =========================================================================
\ 9. Giving the memory back
\ =========================================================================
\
\ The pages of the last answer are yours until the next HTTP-GET, or
\ HTTP-FREE.  Say HTTP-FREE when you have finished, and always before
\ unloading: NEWTASK forgets the words, not the pages, and NextZXOS
\ would believe them in use until the next reset.

: DEMO  ( -- )
    CR ESP-INIT
    IF ." The WiFi chip does not answer." CR
    ELSE
        ." Asking " SITE COUNT TYPE ." ..."
        HOME-PAGE FETCH                 ( status )
        DUP .ANSWER
        GOOD? IF CR .BODY THEN
        HTTP-FREE
    THEN ;

\ =========================================================================
\ 10. Below HTTP
\ =========================================================================
\
\ HTTP is only one of the languages of the Internet.  For another one
\ use the library below it, TCP, which carries bytes and does not ask
\ what they mean:
\
\   TCP-OPEN  ( a n port -- r )     connect
\   TCP-SEND  ( a n -- r )          send n bytes
\   TCP-RECV  ( a n ms -- n2 )      receive; 0 = over, -1 = silence
\   TCP-CLOSE ( -- )
\
\ HELP TCP-OPEN shows its help, and lib/HTTP.f is the longest example.

\ =========================================================================
\ 11. Simple tests (requires NEEDS TESTING; no network needed)
\ =========================================================================
\
\ NEEDS TESTING  DECIMAL          \ lib/testing.f leaves BASE in HEX
\ T{  1200 MAKE-FORM  FORM C@  ->  19  }T
\ T{  0 HTTP-END !  200 GOOD?  404 GOOD?  ->  200 200 =  0  }T
\ T{  -1 HTTP-END !  200 GOOD?  ->  0  }T
\ T{  HTTP-FREE  SCREEN$?  PIECE /PIECE HTTP-READ  ->  0 0  }T
