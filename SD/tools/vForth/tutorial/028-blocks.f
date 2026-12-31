\
\ 028-blocks.f
\ BLOCK: native Forth mass storage -- buffers, screens, LIST, LOAD.
\
\ Long before files, Forth stored both source code and data in fixed-size
\ records called BLOCKs, kept in one big file (or on raw disk).  vForth
\ keeps the tradition: the file !Blocks-64.bin on the SD card is a flat
\ array of records that BLOCK reads into RAM buffers on demand and FLUSH
\ writes back.  This is the substrate the whole Screen# 800-905 corpus
\ (the Starting FORTH transcription) and the AFX sound library run on.
\
\ vForth specifics you must keep straight:
\   * A BLOCK is 512 bytes (not the classic 1024).
\   * A SCREEN is 1 KB = two consecutive blocks: Screen n = BLOCK 2n, 2n+1.
\   * BLOCK ( n -- a ) works in 512-byte block units.
\   * LIST / INDEX / (LINE) / .LINE work in SCREEN units (16 lines of 64).
\ Mixing the two numbering systems is the classic beginner mistake.
\
\ Coming from BASIC: Ch.19  |  doc/basic-to-vforth/
\ Starting FORTH (Brodie): Ch.3, Ch.10  |  vForth screens 882-895
\ Reference: sec.3 "Block / Screen system"
\
\ Load from a clean session:
\   NEEDS TUTORIAL
\   028 TUTORIAL
\ To unload and reload interactively:
\   NEWTASK 028 TUTORIAL
\

MARKER NEWTASK

CR
.( --- Tutorial 028: BLOCK storage loaded. ) CR
.(     Type NEWTASK to unload.          ) CR

\ ===========================================================================
\ 1. Why blocks exist
\ ===========================================================================
\
\ A BLOCK is a 512-byte record stored persistently in !Blocks-64.bin.
\ When you ask for block n, vForth finds (or makes) a 512-byte RAM buffer,
\ reads the record into it, and hands you the buffer address.  You read and
\ write that RAM; a changed buffer reaches the SD card only when it is
\ written back: by FLUSH, or when BLOCK needs that buffer for another
\ block and writes it out first (only if it was marked with UPDATE).
\
\ This decouples slow storage from fast RAM: many BLOCK calls, one FLUSH.
\ It is the original Forth idea of virtual memory -- a uniform window onto
\ mass storage that you address by number, not by filename.

\ ===========================================================================
\ 2. Block vs Screen -- the two numbering systems
\ ===========================================================================
\
\   Screen# N   =   BLOCK 2*N   and   BLOCK 2*N+1
\
\ A Screen is the 1 KB unit a programmer edits and LOADs (16 lines x 64).
\ A Block is the 512-byte unit vForth allocates internally.
\
\   Screen 440  ->  blocks 880 and 881
\   block  881  ->  the second half of screen 440
\
\ Words that take a SCREEN number:  LIST  INDEX  (LINE)  .LINE  LOAD
\ Words that take a BLOCK number:   BLOCK  BUFFER
\
\ Helper to convert, for clarity:

: SCR>BLK  ( screen# -- block# )  B/SCR * ;   \ first block of a screen

.( Try: 1 LIST  to see a brief introduction of BLOCK system.) CR

\ ===========================================================================
\ 3. BLOCK and BUFFER -- getting a buffer address
\ ===========================================================================
\
\   BLOCK  ( n -- a )   read block n from disk into a buffer, return its addr
\   BUFFER ( n -- a )   assign a buffer for block n WITHOUT reading it
\
\ Use BLOCK when you want the existing contents; use BUFFER when you are
\ about to overwrite the whole block (it skips the read).  Both return the
\ address of a 512-byte RAM buffer.
\
\ BUFFER has a second use, as a loan of temporary memory: see section 10.
\
\ Example -- show the raw bytes of block 1 (system metadata):
\   1 BLOCK 64 -TRAILING TYPE

: .BLK-HEAD  ( block# -- )   \ print first 64 bytes of a block
    BLOCK 64 -TRAILING TYPE ;

\ ===========================================================================
\ 4. UPDATE, FLUSH, EMPTY-BUFFERS -- the mark-and-write model
\ ===========================================================================
\
\   UPDATE        ( -- )   mark the most recently referenced buffer as dirty
\   FLUSH         ( -- )   write all dirty buffers back to disk
\   EMPTY-BUFFERS ( -- )   discard all buffers WITHOUT writing (abandon edits)
\
\ The cycle is always: BLOCK (get buffer) -> change bytes -> UPDATE (mark)
\ -> ... -> FLUSH (persist).  Forget UPDATE and your change is silently lost
\ on the next buffer reuse.  Forget FLUSH and it reaches the SD card only
\ whenever its buffer happens to be recycled -- or never, if vForth is
\ switched off first.
\
\ NEEDS SAVE  gives the standard shorthand:  SAVE  =  UPDATE FLUSH
\
\ WARNING: FLUSH writes to !Blocks-64.bin permanently.  The write demo in
\ section 9 targets Screen 10 (blocks 20-21), documented as free scratch
\ space -- do not point it at a screen holding code you care about.

\ ===========================================================================
\ 5. Geometry constants
\ ===========================================================================
\
\   B/BUF  = 512   bytes per block (buffer)
\   B/SCR  = 2     blocks per screen
\   C/L    = 64    characters per line
\   L/SCR  = 16    lines per screen
\
\ Sanity check (run interactively):
\   B/BUF .   => 512
\   C/L L/SCR * .   => 1024   ( = bytes per screen = B/BUF B/SCR * )

: .GEOMETRY  ( -- )
    CR ." B/BUF=" B/BUF .  ." B/SCR=" B/SCR .
       ." C/L="   C/L .    ." L/SCR=" L/SCR .  CR ;

\ ===========================================================================
\ 6. Reading lines: (LINE), .LINE, LIST, INDEX
\ ===========================================================================
\
\   (LINE) ( line# screen# -- a C/L )  copy a line into a buffer, return addr
\   .LINE  ( line# screen# -- )        print one line (TYPE with -TRAILING)
\   LIST   ( screen# -- )              print all 16 lines, set SCR
\   INDEX  ( s1 s2 -- )                print line 0 of screens s1..s2
\
\ (LINE) is the building block: it resolves a (line, screen) pair to a RAM
\ address, transparently crossing the block boundary inside the screen.
\ LIST is what you type to read a screen of source; INDEX gives a table of
\ contents by showing each screen's first (comment) line.
\
\ Try interactively (read-only, safe):
\   882 LIST            \ list screen 882 (the SCREENS/BLOCKS lister)
\   800 810 INDEX       \ table of contents for screens 800..810
\   0 882 .LINE         \ just the title line of screen 882

: .TITLE  ( screen# -- )   0 SWAP .LINE ;   \ print a screen's line 0

\ ===========================================================================
\ 7. LOAD and --> : a block as source code
\ ===========================================================================
\
\   LOAD ( screen# -- )   interpret screen n as Forth source
\   -->  ( -- )           stop loading this screen, continue with the next
\
\ LOAD feeds a screen's text to the interpreter exactly as if you had typed
\ it.  -->  (typed at the end of a screen) chains to screen n+1, so a long
\ program can span many screens.  This is how vForth loads the libraries
\ that NEEDS does not cover, and how the boot AUTOEXEC runs `11 LOAD`.
\
\ --> is immediate, it works even in the middle of a definition.
\
\ Note: classic Forth THRU ( scr1 scr2 -- ) is not in the core: load it
\ with NEEDS THRU, then  800 803 THRU  interprets Screens 800..803.
\ Do not mix THRU with --> chaining: screens already chained-in by -->
\ would be loaded twice.
\

.( Try: 9 LOAD  to print all standard error messages. ) CR

\ ===========================================================================
\ 8. Reserved blocks and switching the block file
\ ===========================================================================
\
\   1 BLOCK        : system metadata + copyright.  Never edited by EDIT; the
\                    core reuses it as the temporary line buffer for
\                    F_INCLUDE, so INCLUDE/NEEDS depend on it.
\                    Try: EMPTY-BUFFERS 1 BLOCK 512 TYPE
\
\   Screens 4-8    : standard error message text (blocks 8-17), read by
\                    ?ERROR -> ERROR -> MESSAGE.
\   Screen 10      : free for end-user scratch (blocks 20-21).
\   Screen 11      : AUTOEXEC -- runs INCLUDE lib/autoexec.f at boot.
\
\   USE ( -- )  <name>   switch the active block file at run time:
\     USE /tools/vforth/myblocks.bin
\
\ USE lets you keep separate block files for separate projects.



\ ===========================================================================
\ 9. Demo: a non-destructive read, and a guarded write
\ ===========================================================================

\ --- read demo: dump a screen's title and first data line, no writes ---
: PEEK-SCREEN  ( screen# -- )
    CR ." Screen "  DUP .  ." :" CR
    DUP .TITLE  CR              \ line 0 (comment/title)
    1 SWAP .LINE  CR ;          \ line 1 (first body line)

\ --- write demo: store a short note into Screen 10, line 0, then persist ---
\ Run SAVE-NOTE only when you accept that block 20 on SD will change.
\ NOTE$ is a counted string: ," lays down length byte + text + NUL,
\ and COUNT ( a -- a+1 n ) splits it into address and length.
NEEDS SAVE

CREATE NOTE$  ," ( tutorial 028 wrote here )"

: SAVE-NOTE  ( -- )
    10 SCR>BLK           ( block# )      \ first block of screen 10 = 20
    BUFFER               ( a )           \ fresh buffer, no read
    DUP B/BUF BLANK      ( a )           \ wipe 512 bytes to spaces
    NOTE$ COUNT          ( a c-addr u )  \ source text and its length
    >R SWAP R>           ( c-addr a u )  \ reorder for CMOVE ( src dst u )
    CMOVE                ( )             \ copy the text onto line 0
    UPDATE FLUSH                         \ persist to !Blocks-64.bin
    ." Wrote note to screen 10. Verify with: 10 LIST" CR ;

\ ===========================================================================
\ 10. Borrowing a buffer: 0 BUFFER as temporary memory
\ ===========================================================================
\
\ The buffers are also 512 bytes each of RAM that nobody uses while a
\ program is not reading blocks.  0 BUFFER lends one of them:
\
\   0 BUFFER ( -- a )   512 bytes of temporary memory, below $E000
\
\ What makes it useful is WHERE it is.  The heap and the Layer 2 screen are
\ both seen through the same window, MMU7 ($E000-$FFFF), one 8K page at a
\ time: when one is there, the other is not.  To carry data from one to
\ the other you need a stop outside the window.  An array made by CREATE
\ and ALLOT would do, but it takes dictionary space for good.
\
\ Why block 0?  It is the only number with no block in the file.  With any
\ other number, whoever asked for that block later would find your bytes
\ in its place, since BLOCK looks in the buffers before reading the disk.
\
\ Each call takes the next buffer in turn, even for the same number: call
\ it twice and you have two different rooms.  Keep the addresses.
\
\ The rules of the loan:
\   * Never UPDATE.  It marks the buffer used last, perhaps this very one,
\     and a marked buffer is written to the block file when it is reused.
\   * It does not last.  BLOCK, LOAD, INCLUDE, NEEDS and FLUSH take the
\     buffers back in turn.  Borrow when the program starts running, not
\     while its source is loading, and do not use blocks in the meantime.
\   * There are few.  #BUFF buffers in all (seven), and the one that holds
\     BLOCK 1 is never lent: borrow six and the seventh request takes
\     back the first room.
\   * The room is not clean: it holds what was there before.
\
\ The demo carries a string from the heap to the first bytes of Layer 2,
\ then reads it back into a second room to show that it arrived.  See
\ tutorial 041 for MMU7!.

NEEDS H"

H" From the heap to Layer 2" CONSTANT CARGO  \ heap address, counted string

VARIABLE ROOM1
VARIABLE ROOM2

: BORROW  ( -- )            \ at run time: INCLUDE is over by then
    0 BUFFER ROOM1 !
    0 BUFFER ROOM2 ! ;

: L2-TOP  ( -- a )          \ first pixel of Layer 2, its page in MMU7
    $12 REG@ 2* MMU7!       \ NextReg $12 counts 16K banks, MMU7! 8K pages
    $E000 ;

: CARRY-DEMO  ( -- )
    BORROW
    MMU7@ >R                             \ the page to put back at the end
    CARGO FAR            ( a )           \ FAR brings the heap page to MMU7
    ROOM1 @  OVER C@ 1+  CMOVE           \ heap -> room 1, length byte too
    ROOM1 @ COUNT        ( a n )
    L2-TOP SWAP CMOVE                    \ room 1 -> Layer 2; heap now hidden
    L2-TOP  ROOM2 @  ROOM1 @ C@  CMOVE   \ Layer 2 -> room 2
    R> MMU7!
    CR ROOM2 @  ROOM1 @ C@  TYPE CR ;

.( Try: CARRY-DEMO  to carry a string through a borrowed buffer.) CR

\ Run it from the prompt:
\   CARRY-DEMO    => From the heap to Layer 2
\ In LAYER2 mode the string shows as a few coloured dots at the top left:
\ each character is the colour of one pixel.

\ ===========================================================================
\ 11. Pitfalls (vForth, silent failures)
\ ===========================================================================
\
\ * Structure across a block boundary: a single definition (e.g. a long
\   colon word or ENUMERATED) must fit inside ONE 512-byte block.  If it
\   straddles the join between the two blocks of a screen, LOAD breaks.
\   Split the definition so it ends before the boundary.
\
\ * NUL byte (0x00) in a screen: LOAD stops interpreting at the NUL with no
\   error message.  If a screen "loads halfway", hunt for a 0x00 with EDIT.
\   There is an old definition named CHECKNULL available in Screen 179
\   that can search for 0x00 in blocks as an example.
\
\ * Block vs screen numbers: LIST 440 reads screen 440 = blocks 880-881.
\   BLOCK 440 reads the 512-byte block 440 = the first half of screen 220.
\   They are different records -- keep the unit straight.

\ ===========================================================================
\ 12. Simple tests (requires NEEDS TESTING; geometry only -- no disk writes)
\ ===========================================================================
\
\ NEEDS TESTING  DECIMAL          \ lib/testing.f leaves BASE in HEX
\ T{  B/BUF           ->  512   }T
\ T{  B/SCR           ->  2     }T
\ T{  C/L L/SCR *     ->  1024  }T
\ T{  10 SCR>BLK      ->  20    }T
\ T{  441 B/SCR /     ->  220   }T   \ block 441 lives in screen 220
\ T{  BORROW  ROOM1 @ ROOM2 @ =  ->  0  }T   \ two calls, two rooms
\ T{  ROOM1 @ $E000 U<  ROOM2 @ $E000 U<  ->  -1 -1  }T   \ below MMU7
