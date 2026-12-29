;  ______________________________________________________________________
;
;  paint-usr.asm  --  paint.bin, the flood fill for BANK n USR
;
;  v-Forth 1.8 companion tool - 2026-12-02
;  MIT License (c) 1990-2026 Matteo Vitturi
;
;  The fill of the .paint dot-command (paint-dot.asm) as a routine in a
;  16K bank, for NextBASIC programs (planners/archive/PAINT-DOT-PLAN.md,
;  sec. 9-13).  From Get_Mode's table lookup to the end the two files
;  are the same, line for line, but for Fill (here a code on BREAK and
;  the pixel count), the Err_ names (numbers here, messages there) and
;  a few variables at the end: a change to the fill goes into both, and
;  diff shows where they part.  Before that, this one differs in where
;  it runs ($C000), how the arguments arrive (numbers already evaluated
;  by BASIC), how an error is told (a number) and how the mode is read
;  (GMODE, not IDE_MODE).
;
;      10 BANK NEW %b: LOAD "paint.bin" BANK %b
;      20 LET r=BANK %b USR(0,x,y)        the current INK
;      30 LET r=BANK %b USR(2,x,y,colour)
;      40 LET n=BANK %b USR(4,x,y)        the same, giving the pixels
;      50 LET n=BANK %b USR(6,x,y,colour)   set by the fill
;      60 IF BANK %b PEEK 11 THEN ...       an error
;
;  The coordinates, colours, edges and screen modes are those of the
;  dot-command (see paint-dot.asm).  NextBASIC evaluates the arguments:
;  any expression, as for PLOT.
;
;  At offsets 0 and 2 the result is a code, not an error report: 0
;  filled, 1 too few arguments, 2 out of screen, 3 invalid colour, 4
;  unknown screen mode, 6 stopped by BREAK, 7 y or colour below 0 or
;  above 65535.  (x is taken by BASIC itself: out of range, it gives
;  report B before the bank is called, safely.)  BREAK stops the fill
;  with 6, but BASIC sees the key too and stops the program with report
;  L.
;
;  Offsets 4 and 6 give the number of pixels the fill has set (0 if the
;  start is on an edge, 0 on an error), up to 65535; LAYER 1,2 can reach
;  98304, and the whole count, 24 bits, is always at offset 8 of the
;  bank: BANK %b DPEEK 8 + 65536 * BANK %b PEEK 10.  Every call leaves
;  its code (the result of offsets 0 and 2) at offset 11.  BREAK gives
;  the pixels set so far.
;
;  No CLEAR is needed: RAMTOP can stay where the boot left it
;  (test/banktest.bas, NextZXOS 2.10a, PAINT-DOT-PLAN sec. 11).  That
;  holds because the routine never gives a ROM report: without CLEAR,
;  ERR_SP is at $FF53, in the 16K the bank covers during BANK USR, and a
;  report from inside the bank resets the machine (MAME, 2026-12-06,
;  PAINT-DOT-PLAN sec. 13).  So FP-TO-BC, not FIND-INT2, whose report B
;  was exactly that.
;
;  Memory: the bank goes on MMU6-7 ($C000-$FFFF), SP arrives in TSTACK
;  ($5BED) and the routine moves it to the top of the bank: the code,
;  the variables, the seed queue and the stack all live in the bank,
;  the queue in what the rest leaves of its 16K (3 bytes a seed).
;  emu/test_paint_usr.py runs it headless, with the real ROM 3.
;
;  Build (from project/dot_PAINT):
;      sjasmplus --zxnext --lst=list/paintusr.lst
;                --sym=list/paintusr.sym source/paint-usr.asm
;  ______________________________________________________________________
;
;  HOW TO READ THIS LISTING
;
;  The flow, from one of the four entries: the arguments -> Get_Mode (which of the six
;  screen modes, and its sizes and driver from the table Modes) ->
;  Check_Range -> Set_Colour -> Set_Origin -> Set_Vectors (the driver
;  plugged in) -> Map_Screen -> Fill -> Unmap_Screen -> back.
;
;  The algorithm (Fill), the scanline span fill: a seed is a pixel
;  known to be inside the area.  Take a seed; if it is not filled yet,
;  widen it left and right to the edges (Widen), fill that span (Span),
;  then look at the rows above and below along the same span and plant
;  a seed at the start of each free run (Seeds).  Repeat until no seed
;  is left.  A whole row segment is done at each step, not a pixel.
;
;  The drivers.  The six modes lay their pixels out in four different
;  ways (a bit a pixel in the ULA order, the same at 512 across, a
;  byte a pixel in Layer 2 or in lo-res).  Fill does not know which:
;  it calls Widen, Span, Seeds, Attr, Row_Start, five jp instructions
;  whose addresses Set_Vectors writes in from the mode's driver table.
;  A table of routines chosen at run time, as a vtable in C++, made
;  here by patching the code.
;
;  One calling convention of NextZXOS is kept here, though no call is
;  made: +3DOS calls through M_P3DOS (IDE_MODE in the dot-command)
;  answer Fc=1 for SUCCESS, and Get_Mode, which reads GMODE instead,
;  answers the same way, so what follows it is the dot's code.
;
;  Z80N instructions used (the Next's extended Z80): nextreg (write a
;  NextReg directly), pixelad (HL = the byte of the ULA pixel x=E,
;  y=D), setae (A = the bit of that pixel in its byte, $80 >> (E and
;  7)).  They replace a dozen instructions of bit shuffling each.
;  ______________________________________________________________________

                DEVICE  ZXSPECTRUMNEXT  ; SAVEBIN needs a device

FP_TO_BC        equ     $2DA2           ; ROM 3: a number off the
                                        ; calculator stack into BC
STKBOT          equ     $5C63           ; the calculator stack: bottom
STKEND          equ     $5C65           ; and first free byte
GMODE           equ     $5C7F           ; graphics layer/mode, low 4 bits
ATTR_P          equ     $5C8D           ; the current attributes
INKL            equ     $5B5F           ; ink for lo-res; then INK2,
                                        ; ATTRULA, ATTRHR, ATTRHC
AREA_TOP        equ     $FF00           ; the queue ends below it,
                                        ; the stack is above it
                org     $C000           ; BANK n USR: the bank on MMU6-7

;  ______________________________________________________________________
;
;  entry from BANK n USR(0,x,y) or BANK n USR(2,x,y,colour): x in BC,
;  the others on the calculator stack, the last one on top.  NextZXOS
;  v2.08 (MAME, 2026-12-02) does not give their number in A nor their
;  types in HL and the flags, as the manual says (A = 17, F = 0, always):
;  the offset tells how many, and STKEND - STKBOT (5 bytes a value)
;  that they are really there.  The colour comes off first, then y.
;
;  Four entry points, a jr each, then the pixel count at offset 8.  A =
;  the offset / 2, kept in Entry: bit 0, a colour is given; bit 1, the
;  result is the pixel count instead of a code.  (A jr is 2 bytes, so
;  the four offsets are 0, 2, 4, 6, as USR(n,...) names them.)

Start:
                jr      .e0                     ; offset 0: x,y
                jr      .e2                     ; offset 2: x,y,colour
                jr      .e4                     ; offset 4: x,y      pixels
                jr      .e6                     ; offset 6: x,y,col. pixels
                ASSERT  $ - Start == 8
                db      0, 0, 0                 ; Pixel_Count, offset 8
                db      0                       ; Last_Code, offset 11
.e0:
                xor     a
                jr      .go
.e2:
                ld      a, 1
                jr      .go
.e4:
                ld      a, 2
                jr      .go
.e6:
                ld      a, 3
.go:
                ld      (Saved_SP), sp
;  a stack of our own on top of the bank: BANK USR leaves SP in TSTACK
;  ($5BED), under STKEND, and FIND-INT2 (FP-TO-BC, now) on a number in
;  floating form
;  (120/2) runs the calculator, whose TEST-ROOM then gives report 4
;  "Out of memory" (MAME, 2026-12-02)
;  (SP = 0: the first push writes at $FFFE-$FFFF, the top of the bank)
                ld      sp, 0                   ; $FFFF down to AREA_TOP
                ld      (Saved_IX), ix
                ld      (Arg_X), bc
                ld      (Entry), a
                ld      hl, 0                   ; no pixels yet: an error
                ld      (Pixel_Count), hl       ; leaves 0 too (bytes 0-1,
                ld      (Pixel_Count + 1), hl   ; then 1-2)
                and     1
                ld      (Has_Colour), a
                ld      hl, (STKEND)
                ld      de, (STKBOT)
                and     a
                sbc     hl, de                  ; bytes on the stack
                ld      de, 5                   ; y
                and     a                       ; Fc=0
                jr      z, .need
                ld      e, 10                   ; y and the colour
.need:
                sbc     hl, de
                jr      c, Usage                ; too few: nothing taken
                ld      a, (Has_Colour)
                and     a
                jr      z, .y
                call    Get_Int                 ; 0-65535, else code 7
                ld      (Arg_Colour), bc
.y:
                call    Get_Int
                ld      (Arg_Y), bc


                call    Get_Mode
                call    Check_Range
                call    Set_Colour
                call    Set_Origin
                call    Set_Vectors
                call    Map_Screen
                call    Fill
                ld      c, a                    ; Fill: 0 or Err_Break
                call    Unmap_Screen
                ld      sp, (Saved_SP)
                ld      ix, (Saved_IX)
                ld      a, c
                ld      (Last_Code), a          ; 0 or Err_Break
                ld      b, 0                    ; BC: USR's result
                ld      a, (Entry)
                and     2
                jr      z, .back                ; offsets 0, 2: the code
                ld      bc, (Pixel_Count)       ; offsets 4, 6: the pixels,
                ld      a, (Pixel_Count + 2)    ; 65535 if more
                and     a
                jr      z, .back
                ld      bc, 65535
.back:
                ret

Usage:
                ld      hl, Err_Usage
;  give up with the code in HL, as USR's result
;  (BC is what USR gives back to BASIC: the value of the expression)
;  Offsets 4 and 6 give 0 pixels on an error; every offset leaves the
;  code at offset 11.  Never a ROM report: without CLEAR, ERR_SP is
;  inside the bank during BANK USR, and the report resets the machine
;  (MAME, 2026-12-06, PAINT-DOT-PLAN sec. 13).
Fail:
                ld      sp, (Saved_SP)
                ld      ix, (Saved_IX)
                ld      a, l
                ld      (Last_Code), a
                ld      b, h                    ; 0: the codes are 1-7
                ld      c, l
                ld      a, (Entry)
                and     2
                ret     z                       ; offsets 0, 2: the code
                ld      c, b                    ; offsets 4, 6: 0 pixels
                ret

;  a number off the calculator stack into BC, 0-65535, else Err_Number.
;  FIND-INT2 is call FP-TO-BC, jr c,REPORT-B, ret z, REPORT-B: the same
;  test here, with a code instead of the report.  FP-TO-BC: Fc=1 above
;  65535, NZ below 0 (the sign).
Get_Int:
                call    FP_TO_BC
                jr      c, .bad
                ret     z
.bad:
                ld      hl, Err_Number
                jr      Fail                    ; SP reset: no return

;  ______________________________________________________________________
;
;  the current mode, as IDE_MODE (A=0: query) would give it.  Returns
;  A = mode (bits 0-1 layer, bits 2-3 sub-mode of layer 1),
;  E = attributes (LAYER 0, 1,1, 1,2, 1,3) or ink (lo-res, Layer 2).
;
;  Then the mode is looked up in the table Modes, and its row (width,
;  height, kind, driver, page) copied with one ldir into the variables
;  Width ... Mmu3_Page, which are in the same order (an ASSERT at the
;  end checks it).

Get_Mode:
;  No IDE_MODE from a bank (M_P3DOS pages BASIC's memory back on
;  $C000, where this code runs): the mode is GMODE's low 4 bits, the
;  same value IDE_MODE gives in A, and E the system variable IDE_MODE
;  reads -- the attributes in LAYER 0 and 1,1-1,3, the ink in lo-res
;  and Layer 2 (verified with INK 224 in LAYER 2,1; MAME, 2026-12-02).
                ld      a, (GMODE)
                and     $0F
                ld      hl, ATTR_P
                jr      z, .colour              ; LAYER 0
                ld      hl, INKL
                cp      $01
                jr      z, .colour              ; LAYER 1,0
                inc     hl                      ; INK2
                cp      $02
                jr      z, .colour              ; LAYER 2
                ld      c, a
                rrca
                rrca
                and     3                       ; 1,1 1,2 1,3: 1 2 3
                add     a, l
                ld      l, a                    ; ATTRULA ATTRHR ATTRHC
                ld      a, c
.colour:
                ld      e, (hl)
                scf                             ; as IDE_MODE: success
                ld      hl, Err_Mode
                jp      nc, Fail                ; +3DOS: Fc=1 is success
                ld      (Mode), a
                ld      c, a
                ld      a, e
                ld      (Fill_Colour), a
                ld      hl, Modes
                ld      b, MODES_N
.find:
                ld      a, (hl)
                cp      c
                jr      z, .found
                ld      de, MODE_SIZE
                add     hl, de
                djnz    .find
                ld      hl, Err_Mode            ; a mode not in the table
                jp      Fail
.found:
                inc     hl
                ld      de, Width
                ld      bc, MODE_SIZE - 1       ; Width ... Mmu3_Page
                ldir
                ret

;  x < Width and y < Height, or Err_Range
;  (x is compared on 16 bits, as hi-res is 512 wide; y must fit a byte)
Check_Range:
                ld      hl, (Arg_X)
                ld      de, (Width)
                and     a
                sbc     hl, de
                jr      nc, .out
                ld      hl, (Arg_Y)
                ld      a, h
                and     a
                jr      nz, .out
                ld      a, (Height)
                dec     a
                cp      l                       ; Height-1 < y ?
                ret     nc
.out:
                ld      hl, Err_Range
                jp      Fail

;  the colour given, if any, into Fill_Colour.  Kind 0 (attributes):
;  0-7, the ink bits of the current attributes; kind 1 (lo-res,
;  Layer 2): 0-255, the palette index itself.
;  (an attribute byte: bit 7 flash, 6 bright, 5-3 paper, 2-0 ink)
Set_Colour:
                ld      a, (Has_Colour)
                and     a
                ret     z
                ld      hl, (Arg_Colour)
                ld      a, h
                and     a
                jr      nz, .bad
                ld      a, (Kind)
                and     a
                ld      a, l
                jr      nz, .store              ; kind 1: any 0-255
                cp      8
                jr      nc, .bad
                ld      l, a
                ld      a, (Fill_Colour)
                and     $F8                     ; keep paper, bright, flash
                or      l
.store:
                ld      (Fill_Colour), a
                ret
.bad:
                ld      hl, Err_Colour
                jp      Fail

;  the pixel the fill starts from, as screen row and column: in LAYER 0
;  y goes up from the bottom line of the upper screen (row 175)
Set_Origin:
                ld      hl, (Arg_X)
                ld      (Col), hl
                ld      a, (Arg_Y)
                ld      c, a
                ld      a, (Mode)
                and     a
                ld      a, c
                jr      nz, .row
                ld      a, 175
                sub     c
.row:
                ld      (Row), a
                ret

;  the routines of the mode's driver into Widen, Span, Seeds, Attr,
;  Row_Start; a mode with no driver yet: Err_Unsupported
;
;  Each of the five is a jp nn, 3 bytes: the opcode, then the address.
;  The loop writes the 2 bytes of the address at Widen+1, skips the
;  next opcode, and so on: code that writes code, once per run.
Set_Vectors:
                ld      hl, (Driver)
                ld      a, h
                or      l
                ld      hl, Err_Unsupported
                jp      z, Fail
                ld      hl, (Driver)
                ld      de, Widen + 1
                ld      b, DRIVER_N
.copy:
                ld      a, (hl)                 ; the address, into jp nn
                ld      (de), a
                inc     hl
                inc     de
                ld      a, (hl)
                ld      (de), a
                inc     hl
                inc     de
                inc     de                      ; over the next jp opcode
                djnz    .copy
                ld      a, (Height)
                dec     a
                ld      (Max_Row), a
                ld      a, (Width)
                dec     a
                ld      (Max_Col), a            ; the byte-a-pixel modes
                xor     a
                ld      (Row_L), a              ; Layer 2 rows start at 0
                ret

;  ______________________________________________________________________
;
;  the screen memory the mode needs on MMU3.  NextBASIC keeps its own
;  page there, not page 11 (the upper half of bank 5): the hi-colour
;  attributes (LAYER 1,3) are in page 11, the video reads them there.
;  Mmu3_Page $FF: Layer 2, whose driver maps its pages itself (L2_Row);
;  here only its first page, 2 x NextReg $12 (a 16K bank number).
;  NextReg $53 is left as found.
;  (the $FF test: inc a turns $FF into 0, Z; dec a puts any other
;  value back as it was)
Map_Screen:
                ld      a, (Mmu3_Page)
                and     a
                ret     z
                ld      a, $53
                call    Read_Reg
                ld      (Saved_MMU3), a
                ld      a, (Mmu3_Page)
                inc     a
                jr      z, .layer2
                dec     a
                nextreg $53, a
                ret
.layer2:
                ld      a, $12                  ; Layer 2 RAM bank
                call    Read_Reg
                add     a, a                    ; 16K bank -> 8K page
                ld      (L2_Base), a
                ld      a, $FF
                ld      (Cur_Page), a           ; none mapped yet
                ret

;  A = NextReg A, read through $243B/$253B with the interrupts off (an
;  interrupt may select another register in between); the interrupt
;  state is kept.  BC kept, E lost.
;  (ld a, i copies IFF2, "interrupts enabled", into the P/V flag: kept
;  on the stack with push af, it says afterwards whether to ei again.
;  jp po: P/V reset, they were off, leave them off)
Read_Reg:
                push    bc
                ld      e, a
                ld      a, i                    ; P/V = IFF2
                push    af
                di
                ld      bc, $243B
                out     (c), e
                inc     b                       ; $253B
                in      e, (c)
                pop     af
                jp      po, .di
                ei
.di:
                ld      a, e
                pop     bc
                ret

Unmap_Screen:
                ld      a, (Mmu3_Page)
                and     a
                ret     z
                ld      a, (Saved_MMU3)
                nextreg $53, a
                ret

;  ______________________________________________________________________
;
;  the fill: the scanline span fill of inc/PAINT.f, with the seeds in a
;  queue (first in, first out) instead of a stack.  The same seeds, the
;  same pixels filled; only the order changes, and with it the room the
;  seeds need: the fill advances as a front, so the queue holds about
;  the seeds of a row or two (256 on a dither of alternate dots, where a
;  stack would need 24000; tried on a model in Python, 2026-12-01).
;  Throughout, C = screen row; the driver routines keep C.
;
;  The queue is a ring: Seed_Tail is where the next seed goes in,
;  Seed_Head where the next one comes out; both go round from
;  Seed_End back to Seed_Base (Wrap).  Seed_Count tells full from empty,
;  as Head = Tail means either.

Fill:
                ld      hl, Seed_Base
                ld      (Seed_Head), hl
                ld      (Seed_Tail), hl
                ld      hl, 0
                ld      (Seed_Count), hl
                ld      a, (Row)
                ld      c, a
                ld      hl, (Col)
                call    Push_Seed
.loop:
                ; the keyboard: in a, ($FE) puts A on the high half of
                ; the address bus, and a 0 bit there selects a half-row
                ; of keys; a key pressed reads as a 0 bit.  Bit 0 is
                ; SPACE in half-row $7F, CAPS SHIFT in half-row $FE
                ld      a, $7F                  ; SPACE: port $7FFE bit 0
                in      a, ($FE)
                rra
                jr      c, .go
                ld      a, $FE                  ; CAPS SHIFT: $FEFE bit 0
                in      a, ($FE)
                rra
                ld      a, Err_Break            ; flags kept
                ret     nc                      ; BREAK: stop, no error
.go:
                call    Pop_Seed
                ret     z                       ; no seeds left: done
                call    Widen
                jr      nz, .loop               ; an edge: nothing to do
                call    Span
;  Span_R - Span_L + 1 pixels more in Pixel_Count, 24 bits.  Every one
;  was free and is now set: Widen spans free pixels only, and a pixel
;  filled is an edge to the next seed, so no span is counted twice.
;  (Span_L and Span_R are 16 bits in every driver)
                ld      hl, (Span_R)
                ld      de, (Span_L)
                and     a
                sbc     hl, de
                inc     hl
                ld      de, (Pixel_Count)
                add     hl, de
                ld      (Pixel_Count), hl
                jr      nc, .counted
                ld      hl, Pixel_Count + 2
                inc     (hl)
.counted:
;  a seed for each free run of the rows above and below
                ld      a, c
                and     a
                jr      z, .below
                dec     c
                call    Seeds
                inc     c
.below:
                ld      a, (Max_Row)
                cp      c
                jr      z, .loop
                inc     c
                call    Seeds
                jr      .loop

;  queue row C, column HL; dropped when the queue is full.  BC, HL kept.
;  (Seed_Cap labels the operand of ld de, SEEDS_N: a test can write a
;  smaller limit there, to see what a full queue does)
Push_Seed:
                push    hl
                ld      hl, (Seed_Count)
Seed_Cap        equ     $ + 1                   ; patched by the test
                ld      de, SEEDS_N
                and     a
                sbc     hl, de
                pop     hl                      ; the column
                ret     nc                      ; full: drop the seed
                ld      d, h
                ld      e, l
                push    hl
                ld      hl, (Seed_Count)
                inc     hl
                ld      (Seed_Count), hl
                ld      hl, (Seed_Tail)
                ld      (hl), c
                inc     hl
                ld      (hl), e
                inc     hl
                ld      (hl), d
                inc     hl
                call    Wrap
                ld      (Seed_Tail), hl
                pop     hl
                ret

;  the first seed of the queue into C (row) and HL (column); Z when
;  the queue is empty
Pop_Seed:
                ld      hl, (Seed_Count)
                ld      a, h
                or      l
                ret     z
                dec     hl
                ld      (Seed_Count), hl
                ld      hl, (Seed_Head)
                ld      c, (hl)
                inc     hl
                ld      e, (hl)
                inc     hl
                ld      d, (hl)
                inc     hl
                call    Wrap
                ld      (Seed_Head), hl
                ex      de, hl
                or      1                       ; NZ: a seed
                ret

;  HL back to Seed_Base when it reaches Seed_End
Wrap:
                ld      a, l
                cp      low Seed_End
                ret     nz
                ld      a, h
                cp      high Seed_End
                ret     nz
                ld      hl, Seed_Base
                ret

;  the routines of the current mode's driver, patched by Set_Vectors:
;  Widen   row C, column HL: NZ if that pixel is an edge, else Z and the
;          span of free pixels through it in Span_L, Span_R
;  Span    fill Span_L..Span_R of row C, attributes through Attr
;  Seeds   queue the first pixel of each free run of row C within
;          Span_L..Span_R
;  Attr    the attribute of the pixel byte at HL; HL kept
;  Row_Start  a byte a pixel: HL = row C, column 0 (L = Row_L); DE kept
;  (jp 0 is a placeholder: the 0 is replaced before any call)
Widen:          jp      0
Span:           jp      0
Seeds:          jp      0
Attr:           jp      0
Row_Start:      jp      0
DRIVER_N        equ     ($ - Widen) / 3

;  ______________________________________________________________________
;
;  ULA pixel layout at $4000: LAYER 0, 1,1 and 1,3 (columns 0-255).
;  The routines walk a row with B = the pixel's bit, HL = its byte, E =
;  its column, and take 8 pixels at once where a whole byte is free ($00)
;  or all edge ($FF).  PIXELAD gives the byte of (E,D), SETAE the bit.
;
;  In a row the 32 bytes are consecutive, left to right, and in a byte
;  bit 7 is the leftmost pixel: moving right is rrc b (and inc l when
;  the bit falls out at the end); moving left is rlc b (dec l).

Ula_Driver:     dw      Ula_Widen, Ula_Span, Ula_Seeds, Ula_Attr, No_Op
Hicol_Driver:   dw      Ula_Widen, Ula_Span, Ula_Seeds, Hicol_Attr, No_Op

Ula_Widen:
                ld      d, c
                ld      e, l
                pixelad
                setae
                ld      b, a
                and     (hl)
                ret     nz                      ; an edge
                push    hl
                push    bc
                push    de
.right:
                ld      a, e
                inc     a
                jr      z, .r_end               ; column 255
                rrc     b
                jr      nc, .r_bit
                inc     l                       ; the next byte
                ld      a, (hl)
                and     a
                jr      nz, .r_bit
                ld      a, e                    ; 8 free pixels
                add     a, 8
                ld      e, a
                ld      b, $01                  ; at the last of them
                jr      .right
.r_bit:
                ld      a, (hl)
                and     b
                jr      nz, .r_end
                inc     e
                jr      .right
.r_end:
                ld      a, e
                ld      (Span_R), a
                pop     de
                pop     bc
                pop     hl
.left:
                ld      a, e
                and     a
                jr      z, .l_end               ; column 0
                rlc     b
                jr      nc, .l_bit
                dec     l                       ; the byte before
                ld      a, (hl)
                and     a
                jr      nz, .l_bit
                ld      a, e                    ; 8 free pixels
                sub     8
                ld      e, a
                ld      b, $80                  ; at the first of them
                jr      .left
.l_bit:
                ld      a, (hl)
                and     b
                jr      nz, .l_end
                dec     e
                jr      .left
.l_end:
                ld      a, e
                ld      (Span_L), a
                xor     a                       ; Z: filled span found
                ld      (Span_L + 1), a
                ld      (Span_R + 1), a
                ret

;  HL, B, E at the first pixel of Span_L..Span_R on row C, D = how many
;  pixels (0 = 256)
Ula_Start:
                ld      a, (Span_L)
                ld      e, a
                ld      d, c
                pixelad
                setae
                ld      b, a
                ld      a, (Span_R)
                sub     e
                inc     a
                ld      d, a
                ret

;  at the first pixel of a byte (B = $80): Z if the whole byte is in
;  the span, that is 8 or more pixels to go
Ula_Eight:
                ld      a, d
                dec     a                       ; 0 (256 to go) -> 255
                cp      7
                jr      c, .no
                xor     a
                ret
.no:
                or      1
                ret

;  past a whole byte: 8 columns on, 8 pixels fewer; Z when none left
Ula_Skip8:
                ld      a, e
                add     a, 8
                ld      e, a
                inc     l
                ld      a, d
                sub     8
                ld      d, a
                ret

Ula_Span:
                call    Ula_Start
.loop:
                bit     7, b
                jr      z, .bit                 ; inside a byte
                call    Ula_Eight
                jr      nz, .bit
                ld      (hl), $FF
                call    Attr
                call    Ula_Skip8
                jr      nz, .loop
                ret
.bit:
                ld      a, (hl)
                or      b
                ld      (hl), a
                rrc     b
                jr      nc, .same
                call    Attr                    ; the byte is done
                inc     l
.same:
                dec     d
                jr      nz, .loop
                ld      a, b
                cp      $80
                ret     z                       ; the last byte is done
                jp      Attr

Ula_Seeds:
                call    Ula_Start
                xor     a
                ld      (Run), a
.loop:
                bit     7, b
                jr      z, .bit                 ; inside a byte
                call    Ula_Eight
                jr      nz, .bit
                ld      a, (hl)
                inc     a
                jr      z, .edges               ; $FF: 8 edges
                dec     a
                jr      nz, .bit                ; mixed: pixel by pixel
                ld      a, (Run)                ; $00: 8 free pixels
                and     a
                call    z, Seed_E
                jr      .skip8
.edges:
                xor     a
                ld      (Run), a
.skip8:
                call    Ula_Skip8
                jr      nz, .loop
                ret
.bit:
                ld      a, (hl)
                and     b
                jr      z, .free
                xor     a                       ; an edge ends the run
                ld      (Run), a
                jr      .next
.free:
                ld      a, (Run)
                and     a
                call    z, Seed_E               ; the first pixel of a run
.next:
                inc     e
                rrc     b
                jr      nc, .same
                inc     l
.same:
                dec     d
                jr      nz, .loop
                ret

;  queue row C, column E, and mark a run as started
Seed_E:
                push    hl
                push    de
                ld      h, 0
                ld      l, e
                call    Push_Seed
                pop     de
                pop     hl
                ld      a, 1
                ld      (Run), a
                ret

;  the 8x8 attribute at $5800 (LAYER 0, 1,1)
;
;  A pixel byte is at  010 y7 y6 y2 y1 y0 | y5 y4 y3 x7 x6 x5 x4 x3
;  its attribute at    010 1 1 0 y7 y6    | y5 y4 y3 x7 x6 x5 x4 x3
;  L is the same; H loses y2-y0 (the pixel row inside the cell) and
;  becomes $58 + y7 y6: three rrca bring y7 y6 to bits 1-0.
Ula_Attr:
                push    hl
                ld      a, h                    ; 010 y7 y6 y2 y1 y0
                rrca
                rrca
                rrca
                and     3                       ; y7 y6
                or      $58
                ld      h, a
                ld      a, (Fill_Colour)
                ld      (hl), a
                pop     hl
                ret

;  the 8x1 attribute at $6000 (LAYER 1,3; page 11 on MMU3)
;  (one attribute byte per pixel byte, at the same place 8K higher:
;  bit 5 of H is the 8K step)
Hicol_Attr:
                set     5, h                    ; $4000 -> $6000
                ld      a, (Fill_Colour)
                ld      (hl), a
                res     5, h
                ret

;  ______________________________________________________________________
;
;  Hi-res, LAYER 1,2, 512x192 (Timex): the ULA layout, but the bytes of
;  a row alternate between the screen at $4000 (columns 0-7, 16-23 ...)
;  and the one at $6000 (8-15, 24-31 ...), page 11 on MMU3; no
;  attributes.  Edge: a pixel set.  The column needs 16 bits: the
;  routines walk a row with B = the pixel's bit, HL = its byte, DE = its
;  column, and stop at Span_R.

Hires_Driver:   dw      Hires_Widen, Hires_Span, Hires_Seeds, No_Op, No_Op

;  HL = the byte of row C, column DE, B = its bit; DE kept
;  (column DE / 2 is the column of a 256-wide screen with the same
;  byte, so pixelad can find it; bit 3 of DE then says which of the
;  two screens; setae takes the bit from the low 3 bits of E, which
;  pop de has put back)
Hi_Addr:
                push    de
                srl     d                       ; byte (DE/2)/8 = DE/16
                rr      e
                ld      d, c
                pixelad
                pop     de
                bit     3, e                    ; odd byte: at $6000
                jr      z, .even
                set     5, h
.even:
                setae
                ld      b, a
                ret

;  HL to the byte on the right, or on the left
;  (from $4000 to the same byte at $6000; from $6000 to the next byte
;  at $4000: the two screens interleave)
Hi_Next:
                bit     5, h
                jr      z, .odd
                res     5, h
                inc     l
                ret
.odd:
                set     5, h
                ret

Hi_Prev:
                bit     5, h
                jr      nz, .even
                set     5, h
                dec     l
                ret
.even:
                res     5, h
                ret

;  Z if DE = Span_R
Hi_At_End:
                ld      a, (Span_R)
                cp      e
                ret     nz
                ld      a, (Span_R + 1)
                cp      d
                ret

;  at the first pixel of a byte: Z if the whole byte is in the span,
;  Span_R - DE >= 7
Hi_Eight:
                push    hl
                ld      hl, (Span_R)
                and     a
                sbc     hl, de
                ld      a, h
                and     a
                jr      nz, .yes
                ld      a, l
                cp      7
                jr      nc, .yes
                pop     hl
                or      1                       ; NZ
                ret
.yes:
                pop     hl
                xor     a                       ; Z
                ret

;  DE on 7 columns, to the last pixel of the byte; HL kept
Hi_Plus7:
                push    hl
                ld      hl, 7
                add     hl, de
                ex      de, hl
                pop     hl
                ret

Hires_Widen:
                ex      de, hl                  ; DE = column
                call    Hi_Addr
                ld      a, b
                and     (hl)
                ret     nz                      ; an edge
                push    hl
                push    bc
                push    de
.right:
                ld      a, e
                inc     a
                jr      nz, .r_go
                bit     0, d
                jr      nz, .r_end              ; column 511
.r_go:
                rrc     b
                jr      nc, .r_bit
                call    Hi_Next
                ld      a, (hl)
                and     a
                jr      nz, .r_bit
                inc     de                      ; 8 free pixels
                call    Hi_Plus7
                ld      b, $01                  ; at the last of them
                jr      .right
.r_bit:
                ld      a, (hl)
                and     b
                jr      nz, .r_end
                inc     de
                jr      .right
.r_end:
                ld      (Span_R), de
                pop     de
                pop     bc
                pop     hl
.left:
                ld      a, d
                or      e
                jr      z, .l_end               ; column 0
                rlc     b
                jr      nc, .l_bit
                call    Hi_Prev
                ld      a, (hl)
                and     a
                jr      nz, .l_bit
                push    hl                      ; 8 free pixels
                ld      hl, -8
                add     hl, de
                ex      de, hl
                pop     hl
                ld      b, $80                  ; at the first of them
                jr      .left
.l_bit:
                ld      a, (hl)
                and     b
                jr      nz, .l_end
                dec     de
                jr      .left
.l_end:
                ld      (Span_L), de
                xor     a                       ; Z: span found
                ret

Hires_Span:
                ld      de, (Span_L)
                call    Hi_Addr
.loop:
                bit     7, b
                jr      z, .bit                 ; inside a byte
                call    Hi_Eight
                jr      nz, .bit
                ld      (hl), $FF
                call    Hi_Plus7
                jr      .next_byte
.bit:
                ld      a, (hl)
                or      b
                ld      (hl), a
                call    Hi_At_End
                ret     z
                inc     de
                rrc     b
                jr      nc, .loop
                call    Hi_Next
                jr      .loop
.next_byte:
                call    Hi_At_End
                ret     z
                inc     de
                call    Hi_Next
                jr      .loop

Hires_Seeds:
                ld      de, (Span_L)
                call    Hi_Addr
                xor     a
                ld      (Run), a
.loop:
                bit     7, b
                jr      z, .bit                 ; inside a byte
                call    Hi_Eight
                jr      nz, .bit
                ld      a, (hl)
                inc     a
                jr      z, .edges               ; $FF: 8 edges
                dec     a
                jr      nz, .bit                ; mixed: pixel by pixel
                ld      a, (Run)                ; $00: 8 free pixels
                and     a
                call    z, Seed_DE
                jr      .skip8
.edges:
                xor     a
                ld      (Run), a
.skip8:
                call    Hi_Plus7
                call    Hi_At_End
                ret     z
                inc     de
                call    Hi_Next
                jr      .loop
.bit:
                ld      a, (hl)
                and     b
                jr      z, .free
                xor     a                       ; an edge ends the run
                ld      (Run), a
                jr      .next
.free:
                ld      a, (Run)
                and     a
                call    z, Seed_DE              ; the first pixel of a run
.next:
                call    Hi_At_End
                ret     z
                inc     de
                rrc     b
                jr      nc, .loop
                call    Hi_Next
                jr      .loop

;  queue row C, column DE, and mark a run as started
Seed_DE:
                push    hl
                push    de
                ex      de, hl
                call    Push_Seed
                pop     de
                pop     hl
                ld      a, 1
                ld      (Run), a
                ret

No_Op:
                ret                             ; no attributes, no Row

;  ______________________________________________________________________
;
;  A byte a pixel, the palette index: Layer 2 and lo-res.  Edge: a pixel
;  of the fill colour, as L1-EDGE in the Forth; an area closed by another
;  colour does not stop the fill.  Row_Start gives the start of a row,
;  column 0, with L = Row_L (0 in Layer 2, 0 or $80 in lo-res), so that
;  a row never crosses a 256-byte boundary; CPIR/CPDR look for edges.
;
;  Layer 2, 256x192: six 8K pages from L2_Base, 32 rows each, mapped one
;  at a time on MMU3 ($6000-$7FFF): row C at page L2_Base + C/32,
;  address $6000 + (C mod 32) * 256.
;  Lo-res, LAYER 1,0, 128x96: rows 0-47 at $4000, rows 48-95 at $6000
;  (page 11 on MMU3), 128 bytes each.
;
;  [Z80] cpir: compare A with (HL), HL+1, BC-1, until equal (Z) or BC
;  = 0; cpdr the same going down.  A search for a byte in one
;  instruction: here, the first pixel of the fill colour.

L2_Driver:      dw      Byte_Widen, Byte_Span, Byte_Seeds, No_Op, L2_Row
Lores_Driver:   dw      Byte_Widen, Byte_Span, Byte_Seeds, No_Op, Lores_Row

;  (a page is mapped only when the row is in another one: Cur_Page
;  remembers which is on MMU3)
L2_Row:
                push    de
                ld      a, c
                rlca                            ; C/32: the top 3 bits
                rlca
                rlca
                and     7
                ld      hl, L2_Base
                add     a, (hl)
                ld      hl, Cur_Page
                cp      (hl)
                jr      z, .mapped
                ld      (hl), a
                nextreg $53, a
.mapped:
                ld      a, c
                and     31
                or      $60
                ld      h, a
                ld      l, 0
                pop     de
                ret

;  (row * 128 into HL: the row shifted right once into L leaves half
;  in A, the high byte, and the lowest bit as $80 in L)
Lores_Row:
                ld      a, c
                ld      h, $40
                cp      48
                jr      c, .half
                sub     48                      ; rows 48-95
                ld      h, $60
.half:
                ld      l, 0
                srl     a                       ; row * 128
                rr      l
                add     a, h
                ld      h, a
                ld      a, l
                ld      (Row_L), a
                ret

;  HL at row C, column E; A lost
;  (an 8-bit add to L is enough: a row never crosses 256)
Byte_At:
                call    Row_Start
                ld      a, l
                add     a, e
                ld      l, a
                ret

;  E = column - Row_L, from L
Byte_Col:
                ld      a, (Row_L)
                ld      e, a
                ld      a, l
                sub     e
                ld      e, a
                ret

Byte_Widen:
                ld      e, l
                call    Byte_At
                ld      a, (Fill_Colour)
                cp      (hl)
                jr      nz, .free
                or      1                       ; NZ: an edge
                ret
.free:
                push    bc
                push    hl
                push    de
;  right: the first edge after the seed
                ld      a, (Max_Col)
                ld      d, a                    ; none: up to the last
                sub     e                       ; pixels to the right
                jr      z, .r_end
                ld      c, a
                ld      b, 0
                inc     hl
                ld      a, (Fill_Colour)
                cpir                            ; HL past the edge, or
                jr      nz, .r_end              ; no edge
                dec     hl
                dec     hl
                call    Byte_Col
                ld      d, e
.r_end:
                ld      a, d
                ld      (Span_R), a
;  left: the first edge before the seed
                pop     de
                pop     hl
                ld      d, 0                    ; none: from column 0
                ld      a, e
                and     a
                jr      z, .l_end
                ld      c, a
                ld      b, 0
                dec     hl
                ld      a, (Fill_Colour)
                cpdr                            ; HL before the edge
                jr      nz, .l_end
                inc     hl
                inc     hl
                call    Byte_Col
                ld      d, e
.l_end:
                ld      a, d
                ld      (Span_L), a
                pop     bc
                xor     a                       ; Z: span found
                ld      (Span_L + 1), a
                ld      (Span_R + 1), a
                ret

Byte_Span:
                push    bc
                ld      a, (Span_L)
                ld      e, a
                call    Byte_At
                ld      a, (Span_R)
                sub     e
                inc     a
                ld      b, a                    ; pixels, 0 = 256
                ld      a, (Fill_Colour)
.loop:
                ld      (hl), a
                inc     l
                djnz    .loop
                pop     bc
                ret

;  B = the fill colour, E = column, D = pixels left (0 = 256)
Byte_Seeds:
                ld      a, (Span_L)
                ld      e, a
                call    Byte_At
                ld      a, (Span_R)
                sub     e
                inc     a
                ld      d, a
                push    bc
                ld      a, (Fill_Colour)
                ld      b, a
.edges:
                ld      a, (hl)                 ; skip the edge pixels
                cp      b
                jr      nz, .run
                inc     l
                inc     e
                dec     d
                jr      nz, .edges
                pop     bc
                ret
.run:
                call    Seed_E                  ; the first of a free run
.in_run:
                inc     l
                inc     e
                dec     d
                jr      z, .done
                ld      a, (hl)
                cp      b
                jr      nz, .in_run
                jr      .edges
.done:
                pop     bc
                ret

;  ______________________________________________________________________
;
;  the modes NextBASIC knows: mode (IDE_MODE A), width, height, kind
;  (0: attributes, colour 0-7; 1: palette index, colour 0-255), the
;  driver (0: not supported yet), the 8K page to map on MMU3 during
;  the fill (0: none; $FF: the driver maps them, Layer 2)
;  (8 bytes a row, MODE_SIZE: Get_Mode finds the mode byte, then copies
;  the 7 after it into Width ... Mmu3_Page)

Modes:
                db      $00
                dw      256
                db      176, 0                  ; LAYER 0
                dw      Ula_Driver
                db      0                       ; page for MMU3: none
MODE_SIZE       equ     $ - Modes
                db      $01
                dw      128
                db      96, 1                   ; LAYER 1,0  lo-res
                dw      Lores_Driver
                db      11                      ; rows 48-95 in page 11
                db      $05
                dw      256
                db      192, 0                  ; LAYER 1,1  ula
                dw      Ula_Driver
                db      0
                db      $09
                dw      512
                db      192, 0                  ; LAYER 1,2  hi-res
                dw      Hires_Driver
                db      11                      ; odd bytes in page 11
                db      $0D
                dw      256
                db      192, 0                  ; LAYER 1,3  hi-colour
                dw      Hicol_Driver
                db      11                      ; attributes in page 11
                db      $02
                dw      256
                db      192, 1                  ; LAYER 2
                dw      L2_Driver
                db      $FF                     ; pages mapped by L2_Row
MODES_N         equ     ($ - Modes) / MODE_SIZE

;  the codes USR returns (Fail: HL into BC)
;  (the same names as the messages of paint-dot.asm: the code that
;  uses them, ld hl, Err_Range, is the same in the two files)
Err_Usage       equ     1
Err_Range       equ     2
Err_Colour      equ     3
Err_Mode        equ     4
Err_Unsupported equ     5               ; every mode has a driver now
Err_Break       equ     6
Err_Number      equ     7               ; y or colour not 0-65535


Code_End:

;  ______________________________________________________________________
;
;  transient area: not saved in the file
;  (SAVEBIN stops at Code_End: these start with whatever is in memory,
;  and are written before they are read.  The queue takes all that is
;  left up to AREA_TOP: SEEDS_N seeds of 3 bytes)

Saved_SP        equ     Code_End
Saved_IX        equ     Saved_SP + 2
Arg_X           equ     Saved_IX + 2    ; the arguments as given
Arg_Y           equ     Arg_X + 2
Arg_Colour      equ     Arg_Y + 2
Has_Colour      equ     Arg_Colour + 2  ; 1 if the colour was given
Mode            equ     Has_Colour + 1  ; IDE_MODE A
Width           equ     Mode + 1        ; of the mode, from Modes
Height          equ     Width + 2
Kind            equ     Height + 1
Driver          equ     Kind + 1        ; the mode's routines, or 0
Mmu3_Page       equ     Driver + 2      ; page for $6000-$7FFF, or 0
Saved_MMU3      equ     Mmu3_Page + 1   ; NextReg $53 before the fill
L2_Base         equ     Saved_MMU3 + 1  ; Layer 2: its first 8K page
Cur_Page        equ     L2_Base + 1     ; Layer 2: the page on MMU3
Fill_Colour     equ     Cur_Page + 1    ; attribute byte, or palette index
Col             equ     Fill_Colour + 1 ; start pixel, screen column
Row             equ     Col + 2         ; start pixel, screen row from top
Max_Row         equ     Row + 1         ; Height - 1
Max_Col         equ     Max_Row + 1     ; Width - 1, low byte
Row_L           equ     Max_Col + 1     ; a byte a pixel: L of column 0
Span_L          equ     Row_L + 1       ; the span on the current row
Span_R          equ     Span_L + 2
Run             equ     Span_R + 2      ; Seeds: inside a free run
Seed_Head       equ     Run + 1         ; the queue: next seed out,
Seed_Tail       equ     Seed_Head + 2   ; next free place,
Seed_Count      equ     Seed_Tail + 2   ; seeds in it
Entry           equ     Seed_Count + 2  ; offset / 2: bit 0 colour given,
                                        ; bit 1 the result is the pixels
Pixel_Count     equ     Start + 8       ; in the code: fixed offsets
Last_Code       equ     Start + 11
Seed_Base       equ     Entry + 1       ; the queue, 3 bytes a seed
SEEDS_N         equ     (AREA_TOP - Seed_Base) / 3
Seed_End        equ     Seed_Base + 3 * SEEDS_N
Area_End        equ     Seed_End

;  the ASSERTs stop the build if a rule the code relies on is broken
Code_Size       equ     Code_End - Start
                DISPLAY ".paint: code ", /D, Code_Size, " bytes"
                DISPLAY ".paint: room for ", /D, SEEDS_N, " seeds"
                ASSERT  SEEDS_N >= 2048         ; no fewer than the Forth
                ; Get_Mode's ldir
                ASSERT  Mmu3_Page + 1 - Width == MODE_SIZE - 1
                ASSERT  DRIVER_N == 5           ; the ..._Driver tables

                SAVEBIN "output/paint.bin", Start, Code_End - Start
