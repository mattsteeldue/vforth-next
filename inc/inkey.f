\
\ inkey.f
\
.( INKEY )
\
\ INKEY ( -- c | 0 )
\ The key just pressed, decoded as KEY does, or 0 when there is none:
\ it never waits, as INKEY$ of BASIC. It reads what the ROM interrupt
\ leaves (bit 5 of FLAGS, $5C3B, set on a new key; LASTK, $5C08) through
\ KEY itself, which finds the key ready and returns at once; the click
\ of KEY (PIP, $5C39) is silenced for the call. To read a stream rather
\ than the keyboard see INKEY# (NEEDS STREAM).
\
: INKEY ( -- c | 0 )
    $5C3B C@ $20 AND IF
        $5C39 C@ >R  0 $5C39 C!
        KEY
        R> $5C39 C!
    ELSE
        0
    THEN ;
