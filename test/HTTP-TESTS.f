\
\ HTTP-TESTS.f
\
\ Tests for lib/HTTP.f, with http://example.com and the true IDE_BANK,
\ the NextZXOS service that gives the 8K-pages.
\
\ Needs an ESP with Internet access: the real Next, or CSpect without
\ UARTReplacement.dll in its directory. Long answers, failures and lack
\ of memory are tried by emu/test_http.py, on the headless emulator.
\

NEEDS HTTP

MARKER TESTING-TASK

NEEDS TESTING

DECIMAL                         \ lib/testing.f leaves BASE in HEX

CREATE H-HOST  ," example.com"
CREATE H-ROOT  ," /"
CREATE H-NONE  ," /no-such-page"
CREATE H-TYPE  ," content-type"
CREATE H-HTML  ," text/html"
CREATE H-DOC   ," <!doctype html>"
CREATE H-BUF   1024 ALLOT
VARIABLE H-FREE

: H-GET  ( path -- status )
    >R  H-HOST COUNT  R> COUNT  80 HTTP-GET ;

\ how many 8K-pages are free: reason 4 of IDE_BANK, the count is in E
: H-PAGES  ( -- n )
    MMU7@ >R
    4 0 0 0 $01BD M_P3DOS 2DROP DROP SWAP DROP 255 AND
    R> MMU7! ;

: H-FIELD  ( -- n )             \ 0 = it is text/html, as COMPARE
    H-TYPE COUNT HTTP-FIELD
    IF DROP H-HTML C@ H-HTML COUNT COMPARE ELSE -1 THEN ;

: H-BODY  ( -- n )              \ 0 = it begins as it should
    H-BUF 1024 HTTP-READ DROP
    H-BUF H-DOC C@ H-DOC COUNT COMPARE ;

H-PAGES H-FREE !
CR H-FREE @ . .( pages of 8K free )

TESTING \ a page

T{ ESP-INIT -> 0 }T
T{ H-ROOT H-GET -> 200 }T
T{ HTTP-END @ -> 0 }T
T{ H-PAGES -> H-FREE @ 1- }T    \ one page in use, the others given back
T{ H-FIELD -> 0 }T
T{ H-BODY -> 0 }T
T{ HTTP-REWIND H-BUF 1024 HTTP-READ 0 -> HTTP-LENGTH }T
T{ H-BUF 1024 HTTP-READ -> 0 }T \ nothing more

CR HTTP-LENGTH D. .( bytes of body )

TESTING \ a page that is not there

T{ H-NONE H-GET -> 404 }T

TESTING \ all the memory is given back

T{ HTTP-FREE H-PAGES -> H-FREE @ }T

CR .( HTTP-TESTS done ) CR
