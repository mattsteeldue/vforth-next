\
\ .overlays.f
\
.( .OVERLAYS )
\
\ List the overlays of lib/OVERLAY.f: page, bytes, name.
\ In a file of its own, out of OVERLAY.f: it is used while developing, and
\ a finished program does not pay its 69 bytes. Load it when no overlay is
\ open, or it is compiled in that one, private to it.
\
NEEDS OVERLAY

\ An entry of OVL-TABLE is three cells: xt of the vocabulary, page, end of
\ the code; the first entry is a sentinel. The code begins at OVL-WIN, so
\ end - OVL-WIN is its length; the name is the one of the vocabulary.
\ C@ for the page: see OVL-BANK.
: .OVERLAYS ( -- )
    OVL-LAST @ 6 +  OVL-TABLE 6 +  ?DO
        CR  I 2+ C@ 4 .R
        I 4 + @ OVL-WIN - 6 .R  SPACE
        I @ <NAME ID.
    6 +LOOP  CR ;
