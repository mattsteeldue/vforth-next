\
\ 054-dma.f
\ Direct Memory Access (DMA) controller on the ZX Spectrum Next.
\
\ The zxnDMA is a single-channel DMA controller that transfers data between
\ memory and memory, memory and I/O ports, and I/O and memory at CPU speed.
\ This tutorial covers continuous-mode transfers: copy, fill, out, and in.
\ Burst mode with fixed-time-transfer (for audio streaming) is reserved for
\ a future Phase 2 library extension.
\
\ The hardware is programmed by writing seven sequential WR0-WR6 register
\ bytes to port $xx6B. The vForth DMA library abstracts this: high-level
\ words like DMA-COPY take (src dest len) on the stack and generate the
\ correct register sequence automatically, eliminating the Z80 "self-modifying
\ code" pattern shown in the hardware manual.
\
\ Authoritative source: ZX Spectrum Next Developer's Guide & Reference Manual
\ rev.3 (doc/zx-next-dev-guide-r3.md in this repo): section 3.3 "DMA",
\ printed pages 43-60 (registers WR0-WR6 on pages 44-53, examples on pages
\ 54-59). See also "DMA and Interrupts" (page 59) for timing implications
\ when running DMA in continuous mode: the CPU is blocked until the transfer
\ completes, and level-triggered maskable interrupts cannot fire during DMA.
\
\ Reference: sec.3.3 (DMA)
\
\ Load from a clean session:
\   NEEDS TUTORIAL
\   054 TUTORIAL
\ To unload and reload interactively:
\   NEWTASK 054 TUTORIAL
\

MARKER NEWTASK

CR
." --- Tutorial 054: DMA (Direct Memory Access) loaded. " CR
.(     Type NEWTASK to unload.                         ) CR

NEEDS DMA
NEEDS .BORDER
NEEDS .PAPER
NEEDS LAYER0
NEEDS LAYER12
NEEDS DUMP              \ to check the results of sections 1 and 2
NEEDS SPEED!            \ for the speed comparison of section 3

\ =========================================================================
\ 1. Basic copy: DMA-COPY transfers a block of memory
\ =========================================================================
\
\ DMA-COPY ( src dest len -- ) transfers len bytes from src to dest at full
\ CPU speed. Both addresses increment after each byte. The CPU is blocked
\ until the transfer completes (continuous mode). This is faster than
\ looping with CMOVE because the hardware takes over the address/counter
\ arithmetic.
\
\ Example: allocate a small source block and copy it to a test destination.
\
\ CAUTION: $E000-$FFFF is not off-limits by address - it is the MMU7
\ window, the single gateway through which any code (the compiler, a
\ library, or your own) reaches the full expansion RAM pool, well
\ beyond the 64K the Z80 can address directly. Its content is simply
\ whichever 8K page a prior MMU7! last selected, and that selection is
\ not tied to one purpose: at compile time (INCLUDE/NEEDS/LOAD),
\ dictionary search pages in the heap pages holding the word headers,
\ but at run time the dictionary is never consulted again (execution
\ runs from already-resolved xt/cfa), so MMU7 is then free for other
\ jobs - paging the LAYER2 framebuffer, decoding a Heap string via FAR
\ (as lib/TUTORIAL.f does, keeping filenames in Heap and only an array
\ of heap-pointers in the dictionary), or, most visibly, LED (lib/LED.f)
\ which pages through as many of the available 8K slots as the file
\ being edited needs - MMU7 as a window onto up to about 2MB of RAM.
\ A DMA transfer may legitimately target $E000-$FFFF, but only once you
\ know - and control - which of these uses currently owns the page
\ mapped there; write before repaging it and you overwrite whatever
\ that owner still needs. This tutorial sidesteps the whole question by
\ using ALLOTed scratch buffers in ordinary dictionary space, owned by
\ the tutorial and safe to overwrite, which need no MMU7 care at all.

CREATE TEST-SRC   $80 ALLOT
CREATE TEST-DEST  $80 ALLOT
$80   CONSTANT TEST-LEN

: .DEMO-COPY
    CR
    TEST-SRC TEST-LEN $55 FILL     \ recognizable pattern for DUMP checks
    .( Copying ) TEST-LEN . .( bytes from ) TEST-SRC HEX U. DECIMAL
    .( to ) TEST-DEST HEX U. DECIMAL CR
    TEST-SRC TEST-DEST TEST-LEN DMA-COPY
    .( Done. ) CR ;

\ =========================================================================
\ 2. Fill: DMA-FILL writes a constant byte repeatedly
\ =========================================================================
\
\ DMA-FILL ( byte dest len -- ) fills len bytes at address dest with a
\ constant byte value. The source address is fixed (pointing to an internal
\ buffer), and the destination address increments. This is faster than
\ looping with FILL for large blocks.
\
\ Example: fill a test area with a pattern byte.

CREATE FILL-DEST  $80 ALLOT
$80   CONSTANT FILL-LEN

: .DEMO-FILL
    CR
    .( Filling ) FILL-LEN . .( bytes at ) FILL-DEST HEX U. DECIMAL
    .( with byte $AA ) DECIMAL CR
    $AA FILL-DEST FILL-LEN DMA-FILL
    .( Done. ) CR ;

\ =========================================================================
\ 3. Memory to I/O: DMA-OUT sends memory bytes to a port
\ =========================================================================
\
\ DMA-OUT ( src ioport len -- ) transfers len bytes from memory (address
\ src, incrementing) to an I/O port (fixed address). The destination port
\ receives all bytes at the same port number in sequence.
\
\ Example: stream colour bands to port $FE, whose bits 2-0 set the border
\ colour. The ULA draws the border while the bytes arrive, so each byte
\ colours the stretch of border being drawn at that moment: the transfer
\ becomes stripes, like a tape loading.
\
\ Two things decide whether you see anything:
\ - the display mode: the border of port $FE shows in LAYER0, so the demo
\   switches to it (and back to LAYER12 at the end);
\ - the length: a scanline lasts about 224 T-states at 3.5 MHz, and the
\   DMA moves a byte every few T-states, so 128 bytes last a handful of
\   scanlines, once - a flash nobody notices, all of one colour if every
\   byte is the same (TEST-SRC holds $55: steady cyan, colour 5). Here a
\   2K buffer of eight-colour bands is sent over and over until [BREAK].
\
\   STRIPES ( run -- )   run = bytes per colour band
\   32 STRIPES           thin bands
\   256 STRIPES          wide bands
\
\ What STRIPES looks like on a real Next (2026-12-23, KS3 board, core
\ 3.03.003, frames captured from the HDMI output and measured; a scanline
\ is 228 T-states at 3.5 MHz, eight times as many clocks at 28 MHz):
\
\   command                   2048 bytes take   clocks per byte
\   0 SPEED!   32 STRIPES     ~55 scanlines     ~6    (7 REG@ not noted)
\   3 SPEED!  256 STRIPES     ~8.3 scanlines    ~7.4  (7 REG@ gives 51)
\
\ - the DMA follows the CPU clock, as the dev guide says (sec.3.3.11):
\   at 28 MHz it is about 6.6 times faster than at 3.5. Not 8, because a
\   byte costs a little more than one clock more there; the reason (a
\   wait state on memory reads?) is not verified;
\ - 0 SPEED!, 32 STRIPES: horizontal bands, a little less than one
\   scanline each, in the Spectrum colour order: black, blue, red,
\   magenta, green, cyan, yellow, white, eight times per transfer
\   (tutorial/054-stripes-32-3mhz.png);
\ - 3 SPEED!, 32 STRIPES: 32 bytes last about 1/8 of a scanline, so the
\   colours change ALONG the line, in short segments
\   (tutorial/054-stripes-32-28mhz.png). For horizontal bands at this
\   speed use 256 STRIPES (tutorial/054-stripes.png, 2026-10-02, on a
\   KS2 board: same picture, bands some 15% taller, cause not looked
\   into - board, core or video mode);
\ - the band edges step sideways from one cycle to the next: the transfer
\   is not synchronised with the frame, so each band starts wherever the
\   beam happens to be, part-way along a scanline;
\ - a long white band ends each transfer: port $FE keeps the last byte
\   sent, a 7, while the CPU checks ?TERMINAL and programs the next
\   DMA-OUT. It comes once per transfer and shrinks at 28 MHz, as work
\   done by the CPU must. To see it change colour, make the last byte
\   black and repeat without refilling the buffer (not tried yet):
\     32 FILL-STRIPES  0 STRIPE-BUF $7FF + C!
\     LAYER0 BEGIN STRIPE-BUF $FE STRIPE-LEN DMA-OUT ?TERMINAL UNTIL
\
\ Until 2026-12-23 this note called 054-stripes.png a 32 STRIPES, and so
\ found a DMA eight times too slow, "as if at 3.5 MHz": with 32 the eight
\ colours come round eight times per transfer, in that picture only once.
\
\ Bit 4 of port $FE drives the speaker and is left at 0 here: OR $10 into
\ the colour in FILL-STRIPES to hear the transfer as well.

CREATE STRIPE-BUF  $800 ALLOT
$800  CONSTANT STRIPE-LEN

: FILL-STRIPES  ( run -- )
    STRIPE-LEN 0 DO           ( run )
        I OVER / 7 AND        ( run colour )
        STRIPE-BUF I + C!     ( run )
    LOOP
    DROP ;

: STRIPES  ( run -- )
    FILL-STRIPES
    LAYER0 CLS
    .( Sending ) STRIPE-LEN . .( bytes from ) STRIPE-BUF HEX U. DECIMAL
    .( to port $FE [border] ) CR
    .( again and again: [BREAK] to stop. ) CR
    BEGIN
        STRIPE-BUF $FE STRIPE-LEN DMA-OUT
        ?TERMINAL
    UNTIL
    $5C48 C@ 8 / .BORDER      \ BORDCR still holds the colour set before
    LAYER12 1 .PAPER ;

: .DEMO-OUT
    32 STRIPES ;

\ =========================================================================
\ 4. I/O to Memory: DMA-IN reads port bytes into memory
\ =========================================================================
\
\ DMA-IN ( ioport dest len -- ) transfers len bytes from an I/O port
\ (fixed address) to memory (address dest, incrementing). The source port
\ delivers all bytes in sequence to incrementing memory locations.
\
\ Example: read bytes from a port into memory (effects depend on port).

CREATE IN-DEST  $10 ALLOT
$10   CONSTANT IN-LEN

: .DEMO-IN
    CR
    .( Reading ) IN-LEN . .( bytes from port $FE [keyboard]  ) CR
    .( into memory at ) IN-DEST HEX U. DECIMAL CR
    $FE IN-DEST IN-LEN DMA-IN
    .( Done. ) CR ;

\ =========================================================================
\ 5. Unload demonstration
\ =========================================================================
\
\ To unload the tutorial and all DMA library words:
\   NEWTASK
\
\ This restores the dictionary to its state before tutorial 054 was loaded.
\ The `NO-DMA` unload anchor (defined inside lib/DMA.f) is forgotten along
\ with the entire DMA-library definition tree.

\ =========================================================================
\ Interactive demonstrations
\ =========================================================================

: DEMO
    .DEMO-COPY
    .DEMO-FILL
    .DEMO-IN
    .DEMO-OUT ;         \ last: runs until [BREAK]

CR
.( Type:  DEMO    to run all demonstrations. ) CR
.( or:     .DEMO-COPY / .DEMO-FILL / .DEMO-OUT / .DEMO-IN  individually. ) CR
.( or:     n STRIPES  for bands of n bytes, e.g. 256 STRIPES ) CR
.( or:     NEWTASK  to unload this tutorial. ) CR

\ =========================================================================
\ NEEDS TESTING  DECIMAL          \ lib/testing.f leaves BASE in HEX
\ =========================================================================
\
\ The demonstrations above are not automated unit tests because DMA behavior
\ depends on real hardware (CSpect emulator or physical ZX Spectrum Next).
\ The headless emulator (emu/repl.py) does not model the zxnDMA controller,
\ so no meaningful stack-effect test is possible.
\
\ Manual CSpect verification checklist (to be confirmed):
\   1. Run DEMO on CSpect and observe that each transfer completes without
\      error.
\   2. Use DUMP to verify that TEST-DEST contains a copy of TEST-SRC
\      (both hold $55 bytes after .DEMO-COPY).
\   3. Use DUMP to verify that FILL-DEST is filled with $AA bytes.
\   4. .DEMO-OUT (32 STRIPES) must show eight-colour bands in the border
\      until [BREAK], then restore the border colour and LAYER12. DMA-IN
\      must return without crashing (its port effect is not visible).
\   5. Load/unload the tutorial multiple times: NEWTASK should restore the
\      dictionary and allow 054 TUTORIAL to reload successfully.
\
\ Status (2026-10-04): tested by the author on real hardware. NEEDS DMA and
\          DEMO run without crashing, and STRIPES draws the border bands
\          (item 4, see section 3): the evidence that the DMA works is
\          tutorial/054-stripes.png, captured from the Next's video
\          output through OBS.
\        (2026-12-23): transfer speed settled on real hardware, the DMA
\          follows the CPU clock (section 3). Items 2 and 3 confirmed:
\          TEST-DEST 32 DUMP all $55, FILL-DEST 32 DUMP all $AA.
\          Item 5 is open.
