\
\ OVERLAY.f
\
.( OVERLAY )
\
\ 8K pages for compiled code, not only for names. Both variants,
\ DOES and DOT (.vforth).
\
\   OVERLAY cccc   ( -- )  take a page and compile there from now on;
\                          the names go in a new vocabulary cccc
\   END-OVERLAY    ( -- )  back to the normal dictionary
\   EXPORT cccc    ( -- )  make cccc, a word of the overlay just closed,
\                          callable from anywhere
\   .OVERLAYS      ( -- )  list them; it needs its own NEEDS .OVERLAYS
\   OVERLAY-ABORT  ( -- )  after an error while compiling one: undo it
\   MMU6-EXECUTE   ( xt -- )  run a word that maps a page of its own on MMU6
\   OVERLAY-DONE   ( -- )  give the pages back to NextZXOS
\   NO-OVERLAY     ( -- )  the same, and remove this module
\
\     NEEDS OVERLAY
\     OVERLAY RULES
\       INCLUDE rules.f
\     END-OVERLAY
\     EXPORT STRIKE
\     FORTH
\
\ How it works. The window is MMU6, $C000-$DFFF, left empty by
\ SYSTEM-RELOCATE (inc/system-relocate.f), which this file runs: below the 
\ window the dictionary and the stack go on sharing one zone, in one piece.
\ Each overlay is compiled to run at $C000, in a page of its own. A word
\ of the overlay has its true body in the window; EXPORT makes a second
\ word of the same name (a "stub") in the dictionary that is always
\ visible: it maps the page, runs the true word and maps the previous
\ page back. Inside its own overlay a word is called directly, at no
\ extra cost for the call (but see the price of each step, below).
\ Through a stub it takes about 21 us (about 590 T-states) more at
\ 28 MHz (MAME, 2026-12-30) and 4 bytes of Return Stack.
\
\ What stays out of an overlay:
\ - words made with CREATE ... DOES> or ;CODE for others to use, and the
\   address of anything private: valid only while that page is mapped;
\ - interrupt routines;
\ - FLOATING, ASSEMBLER, INTERRUPTS, STREAM: they patch the core, run at
\   any moment or map MMU6 themselves. NEEDS them before OVERLAY;
\ - FORTH DEFINITIONS: a private word would be found by everybody.
\ A module loaded by NEEDS inside an overlay is private to it.
\
\ The second inner interpreter. Some words of the core leave their own
\ page on MMU6: any EMIT in .vforth, and in DOES an EMIT to a stream
\ attached to a file (MAME, 2026-12-29). So while the page of an overlay
\ is mapped IX, where every CODE word jumps at its end, points to
\ OVL-NEXT: the usual interpreter preceded by the  nextreg  that maps
\ the page. It is right again before the next cell is read. The price
\ is about 1 us (about 28 T-states) a step at 28 MHz, paid by overlays
\ and by what they call, not by the rest of the program.
\ The other side of it: a word made of Forth words that maps a page of
\ its own on MMU6 ( n $56 REG!  $C000 @ ...) loses it at the next step
\ when an overlay calls it: MMU6-EXECUTE is for that.
\
\ Errors: #02 Dictionary full: the overlay is over 8K, or a definition
\             starts in its last 512 bytes
\         #17 Can't be executed: OVERLAY, EXPORT, FORGET or a stub of
\             another overlay while one is being compiled; SYSTEM-UP
\             before NO-OVERLAY, if it was loaded before OVERLAY;
\             END-OVERLAY or OVERLAY-ABORT when none is; EXPORT of a
\             word that is not in the overlay
\         #18 Can't be compiled: NEEDS SYSTEM-UP, SYSTEM-DOWN or
\             SYSTEM-RELOCATE used before NO-OVERLAY
\         #21 is a protected definition: FORGET of a word in the window
\         #40 NextZXOS Out of memory: no page, or more than 8 overlays
\ Plan and tests on MAME: planners/OVERLAY-PLAN.md.
\

\ SYSTEM-RELOCATE is used once, here: when the system has been moved its
\ code is of no more use, and this MARKER gives back its dictionary and
\ its heap (the author's idea, 2026-12-30). It can run after the move:
\ what it restores (DP, HP, the vocabularies) are addresses below the
\ stack or in the heap, that did not move. If the program had loaded
\ SYSTEM-RELOCATE before, NEEDS does nothing and that copy stays.
\ To move the system back later: NO-OVERLAY  NEEDS SYSTEM-UP  SYSTEM-UP
MARKER OVL-BOOT
NEEDS SYSTEM-RELOCATE

\ 16 bytes lower than SYSTEM-DOWN does: they are for OVL-NEXT.
$BFF0 SYSTEM-RELOCATE

\ The inner interpreter of the overlays, OVL-NEXT below, is assembled
\ here and copied to its place, $BFF0: then this copy goes too. After the first
\ line it is the interpreter of the core (Next_Ptr in L0.asm), byte by
\ byte. If IX was left on an older OVL-NEXT the copy is safe: CMOVE is
\ one CODE word, and on its end the same interpreter is there again,
\ now with the home page.
CREATE OVL-CODE
    $ED C, $91 C, $56 C, (SYSTEM-PAGE) C,   \ nextreg $56, page
    $0A C, $03 C, $6F C,        \ ld a, (bc) inc bc ld l, a
    $0A C, $03 C, $67 C,        \ ld a, (bc) inc bc ld h, a
    $E9 C,                      \ jp (hl)           ; HL = xt
OVL-CODE $BFF0 $0B CMOVE        \ $0B, not 11: BASE may be HEX here

\ OVL-BOOT forgets (SYSTEM-PAGE) too: its value, the page called "home"
\ below, waits on the stack for (OVL-EXIT) and OVL-OFF.
(SYSTEM-PAGE)                   \ home
OVL-BOOT                        \ home

MARKER FORGET-OVERLAY

    BASE @ DECIMAL              \ home base         ; it may be HEX here

$C000 CONSTANT OVL-WIN          \ the window, up to $DFFF

\ _________________________________________________________
\
\ The inner interpreter of the overlays

\ OVL-NEXT is at $BFF0, between LIMIT and the window, not in the
\ dictionary: it was copied there above, before OVL-BOOT. An error in an
\ overlay goes to the prompt with IX still pointing there (QUIT does not
\ touch IX): a MARKER may then remove this module, and new definitions
\ would be compiled over the interpreter in use. There no MARKER can reach
\ it, and SYSTEM-RELOCATE, which could, resets IX.
\ It has no name in the dictionary: only two routines below need it.

\ The operand of its nextreg: one byte, use C@ and C!. It is also the
\ only record of the page that should be on MMU6, so page and
\ interpreter cannot disagree; and it is faster than reading NextReg
\ $56, that takes a select and a read with interrupts off.
$BFF3 CONSTANT OVL-PAGE-PTR

\ Back to the interpreter of the core, with the page as it is.
CODE CORE-NEXT ( -- )
    $DD C, $21 C, (NEXT) ,      \ ld ix, (NEXT)
    $DD C, $E9 C,               \ jp (ix)
    SMUDGE                      \ CODE leaves the name hidden

\ The page there when no overlay runs, "home": 0, bank 0 of BASIC, or $2A
\ in .vforth. (SYSTEM-PAGE) gave it above; it is not read from the
\ register because, after an error and a MARKER that removed this module,
\ the page of an overlay may still be there. Two bytes of code need it,
\ in (OVL-EXIT) and in OVL-OFF: so it stays on the stack until then, and
\ is no constant.
SWAP                            \ base home         ; from (SYSTEM-PAGE)

\ (OVL-EXIT) is the first thing the interpreter runs after a word of an
\ overlay has ended. On the Return Stack (DE) it finds the two cells
\ OVL-ENTER left there: the old page, then the old IP.
\ Its second half maps the page in A and chooses the interpreter: the
\ usual one for the home page, where there is nothing to protect, OVL-NEXT
\ for any other. OVL-OFF and OVL-MAP jump there: HERE DUP leaves its
\ address twice, one for each jr, and ROT puts home on top again.
\ It is in one piece here, and the jr is theirs, because every call of a
\ stub ends here, while they run nearly only when an overlay is compiled
\ (the author's idea, 2026-12-30: 12 T-states less a call).
CODE (OVL-EXIT) ( -- )
    $EB C,                      \ ex de, hl         ; HL = RP
    $7E C,                      \ ld a, (hl)        ; the old page
    $23 C, $23 C,               \ inc hl inc hl
    $4E C, $23 C,               \ ld c, (hl) inc hl ; the old IP
    $46 C, $23 C,               \ ld b, (hl) inc hl
    $EB C,                      \ ex de, hl         ; DE = RP again
    HERE DUP ROT                \ base a a home     ; a: here, A = page
    $32 C, OVL-PAGE-PTR ,       \ ld (OVL-PAGE-PTR), a
    $ED C, $92 C, $56 C,        \ nextreg $56, a    ; MMU6
    $FE C, DUP C,               \ cp home
    $28 C, ' CORE-NEXT HERE 1+ - C,     \ jr z, CORE-NEXT
    $DD C, $21 C, $BFF0 ,       \ ld ix, OVL-NEXT
    $DD C, $E9 C,               \ jp (ix)
    SMUDGE

\ no overlay: the home page and the usual interpreter
CODE OVL-OFF ( -- )             \ base a a home
    $3E C, C,                   \ ld a, home        ; here home leaves
    $18 C, HERE 1+ - C,         \ jr a              ; into (OVL-EXIT)
    SMUDGE

\ map a page in the window
CODE OVL-MAP ( page -- )        \ base a
    $E1 C,                      \ pop hl
    $7D C,                      \ ld a, l
    $18 C, HERE 1+ - C,         \ jr a              ; into (OVL-EXIT)
    SMUDGE                      \ base

\ An error in an overlay, then a MARKER, may have left IX on OVL-NEXT:
\ from here on it is the usual interpreter.
OVL-OFF

\ _________________________________________________________
\
\ The call and the return: (OVL-EXIT) above is the second half

\ A thread of one cell, the xt of (OVL-EXIT). It is no code: OVL-ENTER is
\ called, this one is pointed to by the IP (BC). While a word of an
\ overlay runs, the IP it will go back to points here: so its own EXIT,
\ or jp (ix) if it is CODE, leads to (OVL-EXIT), and neither EXIT nor ;
\ has to be changed.
CREATE OVL-EXIT-PTR  ' (OVL-EXIT) ,

\ "Can't be executed" if f is not zero. Most errors here are this one.
\ It must stay near OVL-ENTER, that reaches it with a jr: see OVERLAY.
: ?CHECK17 ( f -- )  17 ?ERROR ;

\ The code every stub calls. It is not a word to execute, only an
\ address. A stub is
\       call OVL-ENTER          ; its CFA, 3 bytes
\       db   page
\       dw   xt                 ; in the window
\ so the call leaves on SP the address of the page byte.
\ The first two bytes change while an overlay is being compiled: see
\ OVERLAY and OVL-CLOSE.
CREATE OVL-ENTER
    $E1 C,                      \ pop hl            ; HL -> page, xt
    $EB C,                      \ ex de, hl         ; HL = RP, DE -> page
    $2B C, $70 C,               \ dec hl ld (hl), b ; push IP on RP
    $2B C, $71 C,               \ dec hl ld (hl), c
    $3A C, OVL-PAGE-PTR ,       \ ld a, (OVL-PAGE-PTR)
    $2B C, $77 C,               \ dec hl ld (hl), a ; push the page, twice
    $2B C, $77 C,               \ dec hl ld (hl), a ; to push a whole cell
    $1A C, $13 C,               \ ld a, (de) inc de ; the new page
    $32 C, OVL-PAGE-PTR ,       \ ld (OVL-PAGE-PTR), a
    $ED C, $92 C, $56 C,        \ nextreg $56, a    ; the overlay is there
    $DD C, $21 C, $BFF0 ,       \ ld ix, OVL-NEXT   ; and stays there
    $EB C,                      \ ex de, hl         ; DE = RP, HL -> xt
    $4E C, $23 C,               \ ld c, (hl) inc hl
    $66 C, $69 C,               \ ld h, (hl) ld l, c ; HL = xt
    $01 C, OVL-EXIT-PTR ,       \ ld bc, OVL-EXIT-PTR ; where it goes back
    $E9 C,                      \ jp (hl)           ; as EXECUTE does

\ Run a word that maps pages of its own on MMU6: with the interpreter of
\ the core, or its page would be gone at the next step. Then the overlay
\ is mapped back. MMU6-EXECUTE is always visible, so it goes on running
\ with any page in the window; the word must be so too.
: MMU6-EXECUTE ( ... xt -- ... )
    CORE-NEXT EXECUTE  OVL-PAGE-PTR C@ OVL-MAP ;

\ _________________________________________________________
\
\ The pages

\ rst 8 / db $94 (M_P3DOS), service $01BD IDE_BANK, 8K pages of RAM.
\ In: H = 0 main memory, L = reason (0 total, 1 allocate, 3 free,
\ 4 available), E = page. Out: E = page or number of pages. D is not
\ documented: only the low byte of the answer counts, use it as such.
: OVL-BANK ( page reason -- page2 )
    SWAP 0 0 $01BD M_P3DOS      \ hl de bc a f
    40 ?ERROR  2DROP NIP ;

\ One entry an overlay, three cells: xt of its vocabulary, page, end of
\ its code. Entry 0 is a sentinel, xt 0, for OVL-SWEEP; then 8 overlays
\ at most. OVL-LAST points to the entry of the last one.
CREATE OVL-TABLE  0 ,  52 ALLOT         \ 9 entries of 6 bytes
VARIABLE OVL-LAST       OVL-TABLE OVL-LAST !

\ Give back the pages of the overlays whose vocabulary is at a or above.
\ With HERE they are those a MARKER or FORGET has removed: it cannot know
\ of their pages, that are freed here, the next time one is needed. The
\ sentinel is below any a but 0, so the loop ends there.
: OVL-SWEEP ( a -- )
    BEGIN  OVL-LAST @ @ OVER U< 0=
    WHILE  OVL-LAST @ 2+ @ 3 OVL-BANK DROP  -6 OVL-LAST +!
    REPEAT DROP ;

\ _________________________________________________________
\
\ Compiling an overlay

VARIABLE OVL-DP         0 OVL-DP !      \ DP to go back to, 0 if closed
VARIABLE OVL-CUR0                       \ CURRENT before OVERLAY

\ While an overlay is being compiled HERE and PAD are in the window: a
\ word of another overlay that uses them (any number printed does) would
\ write on its own code, silently (seen headless, 2026-12-29). So the last
\ line puts  jr ?CHECK17  on the first two bytes of OVL-ENTER, and the check
\ costs nothing to the calls of a finished program. The flag ?CHECK17 finds on
\ the stack is the address left there by the call of the stub, never 0.
: OVERLAY ( -- cccc )
    OVL-DP @ ?CHECK17
    OVL-OFF                             \ an error may have left another
    HERE OVL-SWEEP
    OVL-LAST @ [ OVL-TABLE 48 + ] LITERAL = 40 ?ERROR   \ 8 already
    CURRENT @ OVL-CUR0 !
\ the page first: if there is none, nothing has been defined yet
    0 1 OVL-BANK                        \ page
\ the vocabulary word itself stays outside, to be found from anywhere.
\ Its name is read only now, from the input, and VOCABULARY leaves
\ nothing on the stack: so its xt is worked out before it exists. A new
\ definition begins at HERE with the mirror pointer, 2 bytes, then its
\ xt. It is used twice: to select the vocabulary now, and in the table.
    HERE 2+ VOCABULARY                  \ page xt
    DUP EXECUTE DEFINITIONS
    6 OVL-LAST +!  OVL-LAST @ !         \ page
    DUP OVL-LAST @ 2+ !
    HERE OVL-DP !
    OVL-MAP  OVL-WIN DP !
\ low byte $18, jr; high byte the distance, from the byte after it
    [ ' ?CHECK17 OVL-ENTER 2+ - 8 LSHIFT $18 + ] LITERAL OVL-ENTER ! ;

\ back to the normal dictionary, CONTEXT left as it is
: OVL-CLOSE ( -- )
    $EBE1 OVL-ENTER !                   \ pop hl, ex de, hl as above
    OVL-DP @ DP !  0 OVL-DP !
    OVL-OFF  OVL-CUR0 @ CURRENT ! ;

\ Over 8K the code has gone on into MMU7, on the names of the heap page
\ mapped there: they are lost. In the first page they are those of the
\ core, and COLD does not bring them back: load vForth again. The
\ redefined : below stops nearly always before that.
: END-OVERLAY ( -- )
    OVL-DP @ 0= ?CHECK17
    HERE DUP OVL-LAST @ 2+ 2+ !         \ end of the code, third cell
    OVL-CLOSE
    $E000 SWAP U< 2 ?ERROR ;

\ After an error in the middle DP, CURRENT and the page are still those
\ of the overlay. Everything goes back to before OVERLAY, its page too:
\ correct the source and load it again. What was there before is read from
\ the vocabulary word, the first thing OVERLAY defined:
\       xt - 2  mirror pointer: DP was here
\       xt      call, 3 bytes; PFA = xt + 3
\       xt + 7  the previous VOC-LINK, third cell compiled by VOCABULARY
\ its name is the last one in CURRENT, and HP was where it begins; its
\ link field is the last name before it.
: OVERLAY-ABORT ( -- )
    OVL-DP @ 0= ?CHECK17
    OVL-CLOSE
    OVL-LAST @ @                        \ xt
    DUP 7 + @ VOC-LINK !
    CURRENT @ @ HP !
    DUP >BODY LFA @ CURRENT @ !
    2- DP !
    CURRENT @ CONTEXT !
    HERE OVL-SWEEP ;                    \ its xt is above HERE now

\ CONTEXT is still the overlay's vocabulary: ' finds the true word there.
\ >IN goes back, to read the same name twice, for ' and for CREATE.
\ CREATE compiles "call <variable code>": its address, the last cell, is
\ replaced with OVL-ENTER. During CREATE, CONTEXT is CURRENT, or it would
\ say "has already been defined" on finding the true word.
: EXPORT ( -- cccc )
    OVL-DP @ ?CHECK17
    >IN @  '  SWAP >IN !                \ xt
    DUP OVL-WIN U< ?CHECK17
    CONTEXT @ >R  CURRENT @ CONTEXT !
    CREATE  OVL-ENTER HERE 2- !
    OVL-LAST @ 2+ @ C,  ,
    R> CONTEXT ! ;

\ NextZXOS does not free the pages by itself, not even at BYE. After
\ this the stubs lead nowhere, and EXPORT makes more of the same:
\ NO-OVERLAY, or a MARKER, removes them. 1 is below any vocabulary.
: OVERLAY-DONE ( -- )
    OVL-DP @ IF  OVERLAY-ABORT  THEN
    OVL-OFF  1 OVL-SWEEP ;

: NO-OVERLAY ( -- )  OVERLAY-DONE FORGET-OVERLAY ;

\ _________________________________________________________
\
\ Core words that must know of the overlays, redefined. Each ends in the
\ old one: a definition does not see its own name until it is closed.

WARNING @  0 WARNING !          \ msg#4 will do

\ CATCH must know of the page of its caller: inc/catch.f sees to it, when
\ it finds OVERLAY. So nothing to do here, unless CATCH was loaded
\ before: then it is loaded again, and the new one hides the old. The
\ first line emulates [IF], as explained there. A module compiled
\ before NEEDS OVERLAY keeps the old CATCH.
-FIND CATCH 0=  ' \ ' NOOP - AND  ' NOOP +
EXECUTE  2DROP  INCLUDE inc/catch.f

\ No definition begins in the last 512 bytes of the window: see
\ END-OVERLAY. No need to ask if an overlay is open: when none is, HERE
\ is below the stack, so below $BFF0, and the test is false by itself.
\ (Whoever moves DP by hand above $DE00 cannot use this : there.)
: : ( -- cccc )
    $DE00 HERE U< 2 ?ERROR  [COMPILE] : ;

\ DP would go into the window: use a MARKER placed before OVERLAY
: FORGET ( -- cccc )
    OVL-DP @ ?CHECK17
    >IN @  ' OVL-WIN U< 0= 21 ?ERROR  >IN !
    FORGET ;

\ As long as this module is there the system stays where it is: OVL-NEXT
\ and OVL-PAGE-PTR are just above LIMIT, and the stacks must not go back
\ into the window. NO-OVERLAY first. inc/system-relocate.f sees to it:
\ it refuses to be loaded (#18) when it finds OVERLAY. Only a copy loaded
\ before this module has to be hidden: [IF] again, as for CATCH.
\ SYSTEM-DOWN needs nothing, it does nothing with LIMIT so low.
-FIND SYSTEM-RELOCATE 0=  ' \ ' NOOP - AND  ' NOOP +
EXECUTE  2DROP  : SYSTEM-RELOCATE -1 17 ?ERROR ;  : SYSTEM-UP SYSTEM-RELOCATE ;

: COLD ( -- )  OVERLAY-DONE COLD ;

\ After BYE, RUN of the loader is a WARM start: the dictionary is still
\ there, and the stubs would call pages that are no longer ours. So the
\ words go too, back to NEEDS OVERLAY.
: BYE ( -- )   NO-OVERLAY BYE ;

WARNING !

BASE !
