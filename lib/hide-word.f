\
\ hide-word.f
\
.( HIDE-WORD )
\
\ Used in the form  HIDE-WORD cccc  so that -FIND, ' and WORDS no longer
\ find  cccc : the link that points to it is patched to skip it, in every
\ vocabulary whose chain passes through it (the chain of a vocabulary
\ goes on into the one it was created in). The link is the one of the
\ definition that follows  cccc, or the vocabulary head when  cccc  is
\ the latest word. Its code and name stay in memory, and so do the
\ definitions that already call it.
\ The hidden word cannot be FORGETted by name: FORGET an earlier word.
\ If  cccc  is the latest word, IMMEDIATE and the like then act on the
\ word before it.
\
\   ##  USE WITH CARE ##
\
\ Heads and links are heap-pointers (ha): FAR maps their page in MMU7.
\ Nothing between FAR and the ! that patches a link changes MMU7.
\
\ walk the chain whose first link is the cell at  a : where a link holds
\ ha  (the NFA of the word to hide), store  lnk  (its own link) there.
: (HIDE-WORD) ( ha lnk a -- ha lnk f )
    BEGIN
        DUP @ ?DUP                  \ ha lnk a ha'
    WHILE
        2OVER DROP OVER =           \ ha lnk a ha' f
        IF
            DROP OVER SWAP !        \ ha lnk
            -1 EXIT
        THEN
        FAR 1 TRAVERSE 1+ NIP       \ ha lnk lfa
    REPEAT
    DROP 0
;

: HIDE-WORD ( -- )
    ' <NAME                         \ nfa
    DUP MMU7@ <FAR                  \ nfa ha
    SWAP 1 TRAVERSE 1+ @            \ ha lnk
    VOC-LINK @                      \ ha lnk v
    BEGIN
        ?DUP
    WHILE
        DUP >R CELL-                \ ha lnk a    ( a = vocabulary head )
        (HIDE-WORD) DROP
        R> @                        \ ha lnk v'
    REPEAT
    2DROP
;
