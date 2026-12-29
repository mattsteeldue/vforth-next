\
\ paint.f
\
\ PAINT - flood fill via Scanline Span Fill (Smith 1979).
\ Replaces the old probe-from-seed-column algorithm that failed on any
\ concave shape (analysis and plan in prompts/PAINT-PLAN.md).
\
\ An explicit seed queue keeps the return-stack depth constant, so
\ large areas cannot overflow the return stack as recursion would.
\ A queue (first in, first out) and not a stack (2026-12-24): the same
\ pixels are filled, but the fill advances as a front, row by row, and
\ the queue holds about the seeds of a row or two. A stack leaves
\ behind the seeds of every row it crosses: on a dither of alternate
\ dots over the whole screen it needs 24257 seeds, the queue 255.
\ The seed queue lives in a dedicated 8K page of expansion RAM,
\ reserved from NextZXOS (service $01BD, IDE_BANK -- see PAINT-ALLOC
\ / PAINT-FREE below) and mapped through MMU7 on each access, the
\ same mechanism lib/LED.f uses for its row paging. This holds 2048
\ seeds (vs. 256 for the previous dictionary-resident $400 ALLOT
\ buffer); on overflow new seeds are silently dropped, which at
\ worst leaves part of a pathological shape unfilled.
\
\ Load it after a graphics library, NEEDS GRAPHICS or any
\ NEEDS LAYERxx-GRAPHICS: it compiles against the vectored primitives
\ PLOT POINT EDGE and the V-RANGE / H-RANGE values they define.
\
.( PAINT )
\ Both libraries define GRAPHICS-COMMON, so after either of them this
\ line loads nothing. On a bare system it brings in the names PAINT
\ compiles against, but no LAYERxx to resolve them: PAINT cannot draw
\ until a NEEDS LAYERxx-GRAPHICS does.
NEEDS GRAPHICS-COMMON
\

\ dedicated 8K page for the seed queue (pages 32-39 are HEAP; 40-47
\ are reserved for purposes such as this one -- see lib/LED.f)
40 CONSTANT PAINT-PAGE

\ seed queue: base address once PAINT-PAGE is mapped onto MMU7;
\ PAINT-MAX is the byte-size bound (2048 seeds of two cells each)
$E000 CONSTANT PAINT-QUEUE
$2000 CONSTANT PAINT-MAX

\ The queue is a ring: seeds go in at the tail and come out at the
\ head, both byte offsets in the page that go round from its end to 0.
\ PAINT-LEN, the bytes in use, tells full from empty: head = tail
\ means either.
VARIABLE PAINT-HEAD
VARIABLE PAINT-TAIL
VARIABLE PAINT-LEN

\ reserve/release PAINT-PAGE via NextZXOS $01BD (IDE_BANK): H:L is
\ passed as one cell (H=0 -> ZX memory, L=reason: 2=reserve, 3=free),
\ DE carries the 8K page id. See the M_P3DOS CODE header (src/F17e.f)
\ for the full ( n1 n2 n3 n4 a -- n5 n6 n7 n8  f ) stack contract.
: PAINT-ALLOC  ( -- )
    2 PAINT-PAGE 0 0 $01BD M_P3DOS
    >R 2DROP 2DROP R>
    IF 40 ERROR THEN            \ out-of-memory: no 8K page available
;

: PAINT-FREE  ( -- )
    3 PAINT-PAGE 0 0 $01BD M_P3DOS
    >R 2DROP 2DROP R>
    DROP
;

VARIABLE PAINT-Y1               \ span bounds on the current row
VARIABLE PAINT-Y2
VARIABLE PAINT-RUN              \ inside-a-free-run flag while seeding

\ move the offset at address a (head or tail) on to the next seed.
\ PAINT-MAX is a power of 2, so AND with PAINT-MAX - 1 makes the wrap;
\ it is also a multiple of 4, so no seed ever straddles the end
: PAINT-NEXT  ( a -- )
    DUP @ 4 +  PAINT-MAX 1- AND
    SWAP !
;

: PAINT-PUSH  ( x y -- )        \ queue a seed; silently drop when full
    PAINT-LEN @ PAINT-MAX U< IF
        PAINT-PAGE MMU7!             \ MMU7 is shared with PLOT/POINT/EDGE
        PAINT-QUEUE PAINT-TAIL @ + 2!
        PAINT-TAIL PAINT-NEXT
        4 PAINT-LEN +!
    ELSE
        2DROP
    THEN
;

: PAINT-POP  ( -- x y tf | ff ) \ tf with the oldest seed, ff if none
    PAINT-LEN @ IF
        PAINT-PAGE MMU7!             \ MMU7 is shared with PLOT/POINT/EDGE
        PAINT-QUEUE PAINT-HEAD @ + 2@
        PAINT-HEAD PAINT-NEXT
        -4 PAINT-LEN +!
        -1
    ELSE
        0
    THEN
;

\ widen y towards 0 up to the last free pixel of the row
: (PAINT-YL)  ( x y -- yl )
    BEGIN
        DUP 0> IF
            2DUP 1- POINT EDGE NOT
        ELSE
            0
        THEN
    WHILE
        1-
    REPEAT
    SWAP DROP
;

\ widen y towards H-RANGE up to the last free pixel of the row
: (PAINT-YR)  ( x y -- yr )
    BEGIN
        DUP H-RANGE 1- < IF
            2DUP 1+ POINT EDGE NOT
        ELSE
            0
        THEN
    WHILE
        1+
    REPEAT
    SWAP DROP
;

\ plot the whole span PAINT-Y1..PAINT-Y2 of row x
: (PAINT-SPAN)  ( x -- x )
    PAINT-Y2 @ 1+  PAINT-Y1 @  DO
        DUP I PLOT
    LOOP
;

\ push one seed per free run of row nx inside the span bounds
: (PAINT-ROW)  ( nx -- nx )
    0 PAINT-RUN !
    PAINT-Y2 @ 1+  PAINT-Y1 @  DO
        DUP I POINT EDGE IF
            0 PAINT-RUN !
        ELSE
            PAINT-RUN @ 0= IF
                DUP I PAINT-PUSH
                1 PAINT-RUN !
            THEN
        THEN
    LOOP
;

\ fill the span through one seed, then queue the rows above and below
: (PAINT-SEED)  ( x y -- )
    2DUP POINT EDGE IF
        2DROP EXIT
    THEN
    2DUP (PAINT-YR) PAINT-Y2 !
    OVER >R (PAINT-YL) PAINT-Y1 ! R>
    (PAINT-SPAN)                ( x )
    DUP IF
        DUP 1- (PAINT-ROW) DROP
    THEN
    DUP 1+ V-RANGE U< IF
        DUP 1+ (PAINT-ROW) DROP
    THEN
    DROP
;

: PAINT  ( x y -- )
    PAINT-ALLOC                     \ reserve the 8K seed-queue page
    0 PAINT-HEAD !  0 PAINT-TAIL !  0 PAINT-LEN !
    PAINT-PUSH
    BEGIN
        PAINT-POP
    WHILE
        (PAINT-SEED)
        ?TERMINAL IF 0 PAINT-LEN ! THEN \ [BREAK] empties the seed queue
    REPEAT
    PAINT-FREE                      \ release the 8K seed-queue page
;
