;  ______________________________________________________________________
;
;  mdr_drv.asm  --  MDR.DRV  NextZXOS driver: the Microdrive channel
;
;  v-Forth 1.8 companion tool - 2026-12-04
;  MIT License (c) 1990-2026 Matteo Vitturi
;
;  A text file in a ZX Microdrive cartridge image (.MDR), opened from
;  NextBASIC as the Interface 1 did with OPEN #4;"m";1;"name":
;
;      .install /nextzxos/mdr.drv
;      .mdv insert M2.MDR             the cartridge goes into the driver
;      OPEN #4,"D>M>name"             read if it exists, write if not
;      PRINT #4;"a line"   or   INPUT #4; LINE a$   INKEY$ #4
;      CLOSE #4
;      .mdv eject                     back to the SD card, if changed
;
;  A driver can reach no file, so the whole image lives in 17 8K pages
;  given to the driver by .install; the dot-command .mdv (project/
;  dot_MDR/source/mdv.asm) reads it in and writes it back.  Plan:
;  planners/MDR-CHANNEL-PLAN.md.
;
;  The Interface 1 rules: a file that exists is opened for reading, one
;  that does not for writing; only PRINT files (RECFLG bit 2 reset);
;  records of 512 bytes, RECFLG bit 1 on the last one.  A full record is
;  written when the next byte comes, the last one by CLOSE #, even when
;  empty.  The sectors are chosen as MDR-PUT of lib/MDR.f chooses them
;  (MDR-FFREE: downward, two by two), so that the cartridge comes out
;  byte for byte as MDR-PUT would leave it.  Every open channel that
;  writes holds one free sector for its last record: PRINT # fails
;  ("Invalid I/O device") rather than CLOSE #.
;
;  Beyond the Interface 1: OPEN #5,"D>M>U>name" opens the file for
;  update (created empty if missing): INPUT # and PRINT # at the same
;  pointer, GO TO # anywhere from 0 to the size.  PRINT # overwrites in
;  place, keeping the checksums right byte by byte; at the end it
;  grows the last record, then chains a new one.  No truncation.  The
;  file keeps the Interface 1 form, records of 512 bytes but the last.
;
;  Errors: NextZXOS turns any error of OPEN # into "Invalid filename",
;  of PRINT # / INPUT # into "Invalid I/O device" or "End of file"; the
;  true reason is kept (Last_Err) and shown by .mdv.
;
;  Memory.  The 512 bytes of the driver are a trampoline: they save
;  MMU4-MMU6, copy the name of OPEN # (it may live in a page about to
;  be mapped out), map the first page of the driver (the code below,
;  org $C000) on MMU6 and call it.  The cartridge is seen two pages at
;  a time on MMU4-MMU5 ($8000-$BFFF): sector i is at byte i*543 of the
;  image, in the pages (i/16) and (i/16)+1.  The stack is below $4000,
;  as NextZXOS promises a driver.
;
;  Pages given by .install (18): 0 the code, 1..17 the image.  The tail
;  of the last one, past the 137923 bytes of the image, holds the
;  control block shared with .mdv (CB_*): "MDRV" when a cartridge is
;  inserted, the flag "changed", the path of the .MDR file.
;
;  .MDR format: 254 sectors of 543 bytes, then the write-protect byte.
;      0  HDFLAG  1       14  HDCHK  checksum of bytes 0-13
;      1  HDNUMB  sector number 254..1
;      4  HDNAME  cartridge label, 10 bytes, blank padded
;     15  RECFLG  bit 1: EOF record, bit 2: reset for a PRINT file
;     16  RECNUM  record number within the file, from 0
;     17  RECLEN  bytes used in this record, up to 512
;     19  RECNAM  file name, 10 bytes, blank padded
;     29  DESCHK  checksum of bytes 15-28
;     30  DATA    512 bytes
;    542  DCHK    checksum of the 512 data bytes
;  A checksum is the sum of the bytes modulo 255.
;
;  Build (from project/drv_MDR):
;      sjasmplus --zxnext --lst=list/mdr_drv.lst --sym=list/mdr_drv.sym
;                source/mdr_drv.asm
;  -> output/mdr.drv
;  ______________________________________________________________________
;
;  HOW TO READ THIS LISTING
;
;  The reference for everything NextZXOS does to a driver is the
;  official "NextZXOS and esxDOS APIs" (in this repo as
;  doc/NextZXOS_and_esxDOS_APIs.md): "Installable device drivers",
;  "Channel support", and the example border.asm / border_drv.asm.
;  The comments marked [API] below repeat what that document says;
;  the rest is how this driver chooses to use it.
;
;  The file is made of four parts, in the order they sit in mdr.drv:
;
;   1. the header, 8 bytes: what .install must know before anything
;   2. the 512 bytes of the driver proper, assembled at 0 (DISP 0)
;   3. the relocation table: where .install must correct them
;   4. one record per 8K page asked for: what to preload into it,
;      where to write its page id; page 0 carries the real code,
;      assembled at $C000 (DISP $C000), where it will run
;
;  Then, past the end of the file, the variables of the code page:
;  plain EQUs, since .install zeroes what is not preloaded.
;
;  The life of a call, e.g. PRINT #4;"A":
;
;   NextBASIC -> the 512 bytes (Api_Entry) with B=$fb, D=handle, E="A"
;     -> the trampoline saves MMU4-MMU6, puts page 0 on MMU6, calls
;        Code_Start at $C000
;       -> Code_Start dispatches on B to Output
;         -> Output maps the cartridge on MMU4-MMU5 as needed
;       <- A, carry flag: the answer
;     <- the trampoline puts MMU4-MMU6 back as they were
;   <- NextBASIC, which never saw its memory change
;
;  Conventions used everywhere:
;   - Fc=0 success, Fc=1 failure: [API] the channel calls answer so
;   - Z/NZ answers a question ("is it free?"): the routine ends with
;     xor a (Z) or with No (or 1: NZ)
;   - IX = the channel at hand, IY = the sector at hand
;   - names of Forth words (MDR-FFREE, MDR-BAD?...) point to lib/MDR.f:
;     the routine does what that word does, on the image in RAM
;  ______________________________________________________________________

DRV_ID          equ     'M'             ; reserved by Garry Lancaster 2026-12-07
NPAGES          equ     18              ; 8K pages asked to .install

; the geometry of a cartridge image
SECT            equ     543             ; bytes per sector in the .MDR
NSECT           equ     254             ; sectors per cartridge
IMAGE           equ     NSECT * SECT + 1        ; 137923

; the resident data of the trampoline, at Res: the only RAM the driver
; can count on whatever is mapped, since it lives in the 512 bytes
; themselves (in DivMMC RAM, see below)
R_PAGES         equ     0               ; 18 page ids, patched by .install
R_MMU4          equ     18              ; MMU4-MMU6 of the caller
R_MMU5          equ     19
R_MMU6          equ     20
R_LEN           equ     21              ; length of the OPEN # name, 255 bad
R_NAME          equ     22              ; the name, "U>" and 10 bytes
R_IXO           equ     34              ; IX of the caller (call $fe)
R_SIZE          equ     36

; the window on the cartridge: pages i/16+1 and i/16+2 of the driver
WIN             equ     $8000
; the control block, in page 17 (mapped on MMU5 by CB_Map).  The image
; ends at byte 137923 - 16*8192 = 6851 = $1AC3 of page 17: the control
; block starts above, at $1C00, in the same page and never in the way
CB_ADDR         equ     $A000 + $1C00
CB_MAGIC        equ     CB_ADDR         ; "MDRV": a cartridge is inserted
CB_DIRTY        equ     CB_ADDR + 4     ; 1: changed since .mdv insert
CB_PATH         equ     CB_ADDR + 8     ; z-string, up to 255 bytes
; the write-protect byte, IMAGE-1 = 137922, in the same mapping: CB_Map
; puts driver pages 16 and 17 on MMU4-MMU5, that is pages 15 and 16 of
; the image (driver page 0 is the code), so byte b of the image is at
; WIN + b - 15*8192
WPROT           equ     WIN + (IMAGE - 1) - 15 * $2000

; Last_Err: the reason of the last failure, for .mdv
E_NOCART        equ     1               ; no cartridge inserted
E_NAME          equ     2               ; name empty or longer than 10
E_TYPE          equ     3               ; not a PRINT file
E_WPROT         equ     4               ; cartridge write protected
E_FULL          equ     5               ; Microdrive full
E_INUSE         equ     6               ; written or updated elsewhere
E_DAMAGED       equ     7               ; records without record 0
E_NOCHAN        equ     8               ; four channels already open
E_WRITE         equ     9               ; Writing to a 'read' file
E_READ          equ     10              ; Reading a 'write' file
E_HANDLE        equ     11              ; no such channel

; a channel, 32 bytes.  The four live in the code page (Chans), and the
; handle NextBASIC gets back from OPEN # is simply 1 + the slot number
C_MODE          equ     0               ; 0 closed, 1 read, 2 write, 3 update
C_NAME          equ     1               ; 10 bytes, blank padded
C_REC           equ     11              ; record at hand
C_POS           equ     12              ; 2: byte in the record / bytes held
C_IDX           equ     14              ; read, update: sector of the record
C_LEN           equ     15              ; 2: read, update: its RECLEN
C_EOF           equ     17              ; read, update: no record after it
C_HEAD          equ     18              ; write, update: MDR-FFREE starts
C_TOT           equ     19              ; 3: bytes read or written
C_BUF           equ     22              ; 2: write: the record buffer
C_SIZE          equ     32
NCHAN           equ     4

; everything assembled from here to OUTEND goes into one file
                OUTPUT  "output/mdr.drv"

;  ______________________________________________________________________
;
;  .DRV header
;
;  [API] 8 bytes that .install reads first.  The id must be unique among
;  the installed drivers: it is the X of "D>X>" in OPEN #.  Bit 7 of the
;  id asks for a call at every IM1 interrupt: not wanted here.  The
;  third byte: bits 0-6 how many 8K DivMMC banks (none), bit 7 "call
;  $80 at .install and $81 at .uninstall".  The fourth: how many 8K
;  pages of the Next's own RAM (0..200): 18.
;
;  org 0 here only to number the header; it is never executed.

                org     0
                db      "NDRV"
                db      DRV_ID                  ; bit 7 = 0: no IM1 entry
                db      (Reloc_End - Reloc_Start) / 2
                db      $80 + 0                 ; no DivMMC bank; call $80/$81
                db      NPAGES                  ; 8K pages of ZX RAM

;  ______________________________________________________________________
;
;  the 512 bytes of the driver, at 0, relocated by .install
;
;  [API] "They are always assembled at origin $0000 and relocated at
;  installation time."  The bytes go on into the file right after the
;  header (file offset 8), but DISP 0 makes SjASMPlus give the labels
;  the addresses they would have from 0: Drv_Start = 0, Res = its
;  offset in the 512 bytes.  ENT, further down, ends the DISP.
;
;  .install loads the 512 bytes into DivMMC RAM, at an address of its
;  own choosing (a multiple of 256), then adds that address to every
;  byte listed in the relocation table.  Only high bytes are listed:
;  with the base a multiple of 256, the low bytes are right already.
;  This code is written to need few of them: three instructions only
;  name an address inside the 512 bytes (Reloc_1..3), and they all load
;  Res, so that everything else goes through IX.  A jr is relative,
;  needs no relocation; a call or jp to a label in here would.
;
;  [API] The driver is entered with interrupts disabled, the stack below
;  $4000 (so MMU2-MMU7 may be paged at will, if put back afterwards),
;  and IX, IY and the alternate registers must come back unchanged.
;
;  Why a trampoline: 512 bytes are too few for the logic of a
;  cartridge (catalogue, free sectors, records, checksums).  The code
;  goes in an 8K page of its own (page 0 below), mapped on MMU6 for the
;  time of the call; the 512 bytes only prepare that and undo it.

                DISP    0
Drv_Start:
; [API] the two entry points: the API at 0, the IM1 routine at 3
Api_Entry:      jr      Api
                nop
Im1_Entry:      ret                             ; never called (id bit 7)

Api:
; IX first: GO TO # ($fe) passes the high half of its 32-bit position
; in IX, and IX is about to become the pointer to Res
Reloc_1:        ld      (Res + R_IXO), ix
                push    ix                      ; [API] IX, IY preserved
                push    iy
Reloc_2:        ld      ix, Res
; The MMU registers are the NextRegs $50-$57 (MMU0-MMU7).  To read a
; NextReg: its number out to port $243B, the value in from $253B.
; B goes $24 -> $25 -> $24 with inc/dec, C stays $3B.  (Writing is
; simpler: nextreg $54, a.)
                push    bc
                ld      bc, $243B               ; save MMU4-MMU6
                ld      a, $54
                out     (c), a
                inc     b
                in      a, (c)
                ld      (ix + R_MMU4), a
                dec     b
                ld      a, $55
                out     (c), a
                inc     b
                in      a, (c)
                ld      (ix + R_MMU5), a
                dec     b
                ld      a, $56
                out     (c), a
                inc     b
                in      a, (c)
                ld      (ix + R_MMU6), a
                pop     bc
                ld      a, b
                cp      $f9
                jr      nz, .call
                ; OPEN #: copy the name at HL, DE bytes, before any paging
                ; [API] HL points to what follows "D>M>", DE is its
                ; length.  That text is BASIC's, often in $8000-$BFFF:
                ; once the cartridge is on MMU4-MMU5 it is out of sight.
                ; R_LEN: the length if 1..12, 255 if longer (DE > 255
                ; included); nothing copied unless 1..12
                ld      a, d
                and     a
                jr      nz, .long
                ld      a, e
                cp      13
                jr      c, .len
.long:          ld      a, $ff
.len:           ld      (ix + R_LEN), a
                cp      13
                jr      nc, .call
                and     a
                jr      z, .call
                push    bc
                push    de
                push    hl
                ld      c, a                    ; BC = length
                ld      b, 0
                ; DE = IX + R_NAME.  A 16-bit add with A only: E + n
                ; into E, then D + carry is (E + D + carry) - E
                push    ix
                pop     de
                ld      a, e
                add     a, R_NAME
                ld      e, a
                adc     a, d
                sub     e
                ld      d, a
                ldir                            ; HL (BASIC) -> DE (Res)
                pop     hl
                pop     de
                pop     bc
.call:
                ; Res + R_PAGES holds the id of page 0, patched there by
                ; .install: the code is mapped and called at $C000.
                ; IX = Res, B = the call, DE and HL as NextBASIC gave them
                ld      a, (ix + R_PAGES)       ; the code on MMU6
                nextreg $56, a
                call    Code_Start
                ; back: A and the flags are the answer, keep them; IX
                ; may have been used by the code, set it again
                push    af
Reloc_3:        ld      ix, Res
                ld      a, (ix + R_MMU4)
                nextreg $54, a
                ld      a, (ix + R_MMU5)
                nextreg $55, a
                ld      a, (ix + R_MMU6)
                nextreg $56, a
                pop     af
                pop     iy
                pop     ix
                ret

; the resident data (R_*): in the 512 bytes, so reachable at any time
Res:            ds      R_SIZE

Drv_End:
                ; the build stops if the driver grows past 512 bytes,
                ; else it is padded to 512 exactly
                ASSERT  Drv_End - Drv_Start <= 512
                ds      512 - (Drv_End - Drv_Start)
                ENT

; each relocation: the offset of the high byte of an address
; [API] "Each relocation is the offset of the high byte of an address to
; be relocated."  ld (nn),ix and ld ix,nn are DD 22 lo hi and DD 21 lo
; hi: the high byte is the 4th, at the label + 3.  The labels are
; offsets in the 512 bytes thanks to DISP 0.  The count goes in byte 5
; of the header, computed from these two labels.
Reloc_Start:
                dw      Reloc_1 + 3
                dw      Reloc_2 + 3
                dw      Reloc_3 + 3
Reloc_End:

;  ______________________________________________________________________
;
;  the 18 pages: page 0 preloaded with the code, the others empty; each
;  page id is patched into Res
;
;  [API] For each page asked for in the header, in order, one record:
;      db  number of patches
;      dw  number of bytes to preload (0..8192; the rest is zeroed)
;      ... the bytes to preload
;      dw  for each patch, an offset in the 512 bytes
;  .install allocates the page, preloads it, and writes its page id at
;  each offset.  That is how the driver learns which pages it got.
;  [API] The first patch of each page must never be changed by the
;  driver: .uninstall reads it there to give the page back.  Here there
;  is one patch per page, Res + R_PAGES + k, and nothing writes there.

                db      1                       ; page 0: one patch
                dw      Code_End - Code_Start   ; preloaded bytes
Code_Image:
                ; the code runs with page 0 on MMU6, at $C000: DISP
                ; $C000 makes the labels say so, while the bytes go on
                ; into the file right here.  The MMU, not .install,
                ; places it: no relocation needed, call and jp are free
                DISP    $C000
;  ______________________________________________________________________
;
;  the code, on MMU6; IX = Res on entry, B = call, DE, HL as given
;
;  [API] the calls a driver may receive in B:
;      $80 $81         install / uninstall (header bit 7)
;      $00..$7f        free for the driver's own API (M_DRVAPI): here
;                      1 and 2, used by .mdv
;      $f9..$ff        the channel calls of OPEN #, CLOSE #, PRINT #,
;                      INPUT #, RETURN #, GO TO #, DIM #
;  Anything else: Unsupported.

Code_Start:
                ld      (Res_Ptr), ix
                ld      a, b
                cp      $80
                jp      z, Init
                cp      $81
                jp      z, Shutdown
                cp      1
                jp      z, Get_Page
                cp      2
                jp      z, Status
                cp      $f9
                jp      z, Open
                cp      $fa
                jp      z, Close
                cp      $fb
                jp      z, Output
                cp      $fc
                jp      z, Input
                cp      $fd
                jp      z, Get_Ptr
                cp      $fe
                jp      z, Set_Ptr
                cp      $ff
                jp      z, Get_Size
Unsupported:
                xor     a                       ; A=0, Fc=1
                scf
                ret

;  fail with the reason A: kept in Last_Err; A=0 (Invalid I/O device,
;  Invalid filename), Fc=1
;  [API] an error is Fc=1; A=0 lets NextBASIC pick its own message,
;  which is all a driver can get across.  The true reason waits here
;  until .mdv asks for it (call 2)
Fail:
                ld      (Last_Err), a
                xor     a
                scf
                ret

;  ______________________________________________________________________
;
;  $80: install.  The page ids into Pg, every channel closed
;
;  Called once by .install, after the patches: Res + R_PAGES (IX)
;  holds the 18 page ids.  A copy in the code page, Pg, is easier to
;  reach from here.  Fc=1 would make .install fail.

Init:
                push    ix                      ; HL = IX: there is no
                pop     hl                      ; ld hl, ix
                ld      de, Pg
                ld      bc, NPAGES
                ldir
                ; fill: one 0 in the first byte, then ldir copies each
                ; byte onto the next, all the way along
                ld      hl, Chans
                ld      de, Chans + 1
                ld      bc, C_SIZE * NCHAN - 1
                ld      (hl), 0
                ldir
                xor     a
                ld      (Last_Err), a
                ret                             ; Fc=0

;  $81: uninstall, refused while a channel is open or the cartridge
;  holds changes not yet written back by .mdv eject
;  (Fc=1 makes .uninstall answer "Driver in use".  The pages are
;  given back by .uninstall itself, from the first patch of each)
Shutdown:
                call    Count
                ld      a, d
                and     a
                scf
                ret     nz
                call    Inserted
                jr      nz, .ok
                ld      a, (CB_DIRTY)
                and     a
                scf
                ret     nz
.ok:            xor     a
                ret

;  B=1: E = 0..17 -> E = A = the id of that page (for .mdv)
;  .mdv is a dot-command: it can read the .MDR file from the SD card,
;  which the driver cannot, but it must find the pages that hold the
;  image.  It asks here, then maps them itself
Get_Page:
                ld      a, e
                cp      NPAGES
                ccf                             ; Fc=1 if E >= NPAGES
                ret     c                       ; out of range
                ld      hl, Pg
                add     hl, de                  ; D = 0 expected
                ld      a, d
                and     a
                scf
                ret     nz
                ld      a, (hl)
                ld      e, a
                and     a                       ; Fc=0
                ret

;  B=2: D = open channels, E = those writing, C = Last_Err, B = 0
;  what .mdv shows, and what it checks before insert, eject, discard
Status:
                call    Count
                ld      a, (Last_Err)
                ld      c, a
                ld      b, 0
                xor     a
                ret

;  D = open channels, E = those writing
;  (only mode 2 counts as writing: each such channel holds a sector in
;  reserve for the record CLOSE # will write.  An update channel needs
;  none: its last record is always on the cartridge already)
Count:
                ld      hl, Chans
                ld      bc, NCHAN * 256         ; B = NCHAN for djnz
                ld      de, 0
.loop:          ld      a, (hl)                 ; C_MODE is byte 0
                and     a
                jr      z, .next
                inc     d
                cp      2
                jr      nz, .next
                inc     e
.next:          ld      a, l                    ; HL += C_SIZE
                add     a, C_SIZE
                ld      l, a
                jr      nc, .nc
                inc     h
.nc:            djnz    .loop
                ret

;  ______________________________________________________________________
;
;  the cartridge in the window
;
;  The image takes 17 pages, but only two are mapped at a time, on
;  MMU4-MMU5 ($8000-$BFFF).  A sector of 543 bytes may straddle two
;  pages, so the window is two pages wide: map the page where the
;  sector starts and the next one, and the whole sector is in sight.

;  map the sectors i/16 .. i/16+1 for sector A, HL = its address
;
;  Sector i starts at byte i*543 of the image.  The trick: map from
;  page i/16 (not the true page, i*543/8192), then the offset in the
;  window is
;      i*543 - (i/16)*8192  =  i*31 + i*512 - (i/16)*16*512
;                           =  i*31 + (i mod 16)*512
;  which is easy to compute and never past 253*31 + 15*512 = 15523:
;  the sector ends below 15523 + 543 < 16384, inside the two pages.
;  The pages of the image are Pg+1.. (Pg+0 is the code page).
Sec:
                ld      e, a                    ; DE = i
                ld      d, 0
                ld      l, a
                ld      h, d
                add     hl, hl
                add     hl, hl
                add     hl, hl
                add     hl, hl
                add     hl, hl                  ; 32 i
                sbc     hl, de                  ; 31 i (no carry above)
                ld      a, e                    ; superfluous, already in E, but the next instructions need it in A
                and     15
                add     a, a                    ; (i mod 16) * 512
                add     a, h                    ; (as a count of 256s)
                or      high WIN                ; + $8000: H < $40 here
                ld      h, a                    ; WIN + i*543 - (i/16)*8192
                ld      a, e
                rrca                            ; four rotations and a
                rrca                            ; mask: A / 16
                rrca
                rrca
                and     15                      ; i/16
                push    hl
                ld      hl, Pg + 1
                add     a, l                    ; Pg does not cross 256
                ld      l, a
                ld      a, (hl)
                nextreg $54, a
                inc     hl
                ld      a, (hl)
                nextreg $55, a
                pop     hl
                ret

;  IY = sector A
;  (the fields of a sector are then (iy + 15), (iy + 16)...: the
;  offsets of the .MDR format in the header, as they are)
Sec_IY:
                call    Sec
                push    hl
                pop     iy
                ret

;  the last two pages: the control block and the write-protect byte
CB_Map:
                ld      a, (Pg + 16)
                nextreg $54, a
                ld      a, (Pg + 17)
                nextreg $55, a
                ret

;  Z if a cartridge is inserted (CB_Map done)
;  .mdv insert writes "MDRV" after loading the image, eject and discard
;  erase it: the driver itself never loads nor unloads a cartridge
Inserted:
                call    CB_Map
                ld      hl, CB_MAGIC
                ld      de, Txt_Magic
                ld      b, 4
.loop:          ld      a, (de)
                cp      (hl)
                ret     nz
                inc     hl
                inc     de
                djnz    .loop
                ret

Txt_Magic:      db      "MDRV"

;  the image in RAM differs from the .MDR file: .mdv eject must write it
Set_Dirty:
                call    CB_Map
                ld      a, 1
                ld      (CB_DIRTY), a
                ret

;  sum modulo 255 of BC bytes at HL: A; E = their xor; HL past them
;
;  Modulo 255 with no division: add each byte, and when the sum passes
;  255 add the carry back in (adc a, 0), since 256 = 1 modulo 255.  The
;  running sum stays in 0..255, where 255 means 0: it is made 0 at the
;  end.  The xor comes for free, Bad needs it.
Sum:
                ld      de, 0
.loop:          ld      a, d
                add     a, (hl)
                adc     a, 0                    ; the carry back in
                ld      d, a
                ld      a, e
                xor     (hl)
                ld      e, a
                inc     hl
                dec     bc
                ld      a, b                    ; dec bc sets no flag:
                or      c                       ; BC = 0 tested by hand
                jr      nz, .loop
                ld      a, d
                inc     a
                jr      nz, .ok
                ld      d, a                    ; 255 is 0
.ok:            ld      a, d
                ret

;  Fc=1 if sector IY is bad, as MDR-BAD? says: number 255, or a wrong
;  data checksum on data whose xor is zero
;  (the same test as mdr.pl and MDR-BAD?, so that the three agree on
;  which sectors may be used)
Bad:
                ld      a, (iy + 1)             ; HDNUMB
                inc     a
                scf
                ret     z                       ; 255: bad
                push    iy
                pop     hl
                ld      bc, 30
                add     hl, bc                  ; DATA
                ld      bc, 512
                call    Sum                     ; HL ends on DCHK
                cp      (hl)
                ret     z                       ; Fc=0
                ld      a, e
                and     a
                ret     nz                      ; Fc=0
                scf
                ret

;  NZ if the descriptor of sector IY says used: EOF or 512 bytes
;
;  A sector holds a record if it is the last of a file (RECFLG bit 1)
;  or a full one: RECLEN = 512 = $0200, whose high byte (iy + 18) has
;  bit 1 set.  A free sector has neither.  (MDR-STATUS)
Desc_Used:
                ld      a, (iy + 15)
                and     2
                ret     nz
                ld      a, (iy + 18)
                and     2
                ret

;  Z if sector IY is used (status 1 of MDR-STATUS)
Is_Used:
                call    Desc_Used
                jp      z, No
                call    Bad
                jp      c, No
                xor     a
                ret

;  Z if sector IY is free (status 0)
Is_Free:
                call    Desc_Used
                jp      nz, No
                call    Bad
                jp      c, No
                xor     a
                ret
No:             or      1                       ; NZ
                ret

;  Z if sector IY bears the name of channel IX
;  (RECNAM at IY+19 against C_NAME at IX+1, 10 bytes)
Name_Is:
                push    iy
                pop     hl
                ld      de, 19
                add     hl, de
                push    ix
                pop     de
                inc     de
                ld      b, 10
.loop:          ld      a, (de)
                cp      (hl)
                ret     nz
                inc     hl
                inc     de
                djnz    .loop
                ret

;  the first used sector holding record A of the file of channel IX:
;  A = its index, IY on it, Fc=0; Fc=1 if none (MDR-REC)
;
;  There is no directory on a Microdrive: a file is the set of sectors
;  bearing its name, each telling its record number.  Finding record n
;  means going through the sectors until one says "name, record n".
;  (The record number is the cheapest test, so it comes first)
Find_Rec:
                ld      (Want), a
                xor     a
.loop:          ld      (Cur), a
                call    Sec_IY
                ld      a, (Want)
                cp      (iy + 16)               ; RECNUM
                jr      nz, .next
                call    Name_Is
                jr      nz, .next
                call    Is_Used
                jr      nz, .next
                ld      a, (Cur)
                and     a
                ret
.next:          ld      a, (Cur)
                inc     a
                cp      NSECT
                jr      c, .loop
                scf                             ; none
                ret

;  Z if some used sector bears the name of channel IX
;  (asked when record 0 is missing: if other records of the name are
;  there, the file is damaged, not absent)
Any_Name:
                xor     a
.loop:          ld      (Cur), a
                call    Sec_IY
                call    Name_Is
                jr      nz, .next
                call    Is_Used
                ret     z
.next:          ld      a, (Cur)
                inc     a
                cp      NSECT
                jr      c, .loop
                jp      No

;  the sector last numbered n, for each n (255 none), and the highest
;  number: MDR-MAP and MDR-MAXH of MDR-SCAN
;
;  The image stores the sectors in the order of the file, but each one
;  carries its own number, HDNUMB, the one the Interface 1 reads on the
;  tape.  Map turns a number into a position in the image.  It is page
;  aligned (see the variables at the end): H = high Map, L = n, and
;  (hl) is the entry, no addition needed.
Build_Map:
                ld      hl, Map
                ld      de, Map + 1
                ld      bc, 255
                ld      (hl), 255
                ldir
                xor     a
                ld      (Max_H), a
.loop:          ld      (Cur), a
                call    Sec_IY
                ld      l, (iy + 1)             ; HDNUMB
                ld      h, high Map
                ld      a, (Cur)
                ld      (hl), a
                ld      a, (Max_H)
                cp      l
                jr      nc, .next
                ld      a, l
                ld      (Max_H), a
.next:          ld      a, (Cur)
                inc     a
                cp      NSECT
                jr      c, .loop
                ret

;  Z if sector number A is free, Cur its index (MDR-FREE?)
Free_Num:
                ld      l, a
                ld      h, high Map
                ld      a, (hl)
                cp      255
                jp      z, No
                ld      (Cur), a
                call    Sec_IY
                jp      Is_Free

;  the next free sector for channel IX: A = its index, Fc=0; Fc=1 if
;  none.  Down from the head; the head goes two sectors further
;  (MDR-FFREE)
;
;  On a real Microdrive the tape is a loop and the sector numbers go
;  down as it runs.  The Interface 1, after a sector, cannot write the
;  very next one in time (the motor latency, says lib/MDR.f): it takes
;  the following free one, two numbers further on.  C_HEAD plays the
;  tape head: it goes down, and from 1 back to Max_H.  Doing the same,
;  the driver leaves the sectors where the Interface 1 would have.
F_Free:
                ld      a, (Max_H)
                inc     a
                ld      b, a                    ; Max_H+1 tries (0 = 256)
                ld      a, (ix + C_HEAD)
.loop:          ld      (Head), a
                push    bc
                call    Free_Num
                pop     bc
                jr      z, .found
                ld      a, (Head)
                dec     a
                jr      nz, .k
                ld      a, (Max_H)              ; past 1: round the loop
.k:             djnz    .loop
                scf
                ret
.found:         ld      a, (Head)
                sub     2
                jr      z, .wrap
                jr      nc, .set
.wrap:          ld      hl, Max_H               ; 0 or below: + Max_H
                add     a, (hl)
.set:           ld      (ix + C_HEAD), a
                ld      a, (Cur)
                and     a
                ret

;  Fc=0 if there are A free sectors at least (MDR-FREES, stopping
;  early), Fc=1 if not
;  (before a write, the check that every writing channel will still
;  find a sector for its last record: see Count)
Have_Free:
                ld      (Need), a
                ld      a, 1
.loop:          ld      (Num), a
                ld      hl, Max_H
                cp      (hl)
                jr      z, .try
                jr      nc, .fail               ; past Max_H
.try:           call    Free_Num
                jr      nz, .next
                ld      hl, Need
                dec     (hl)
                ret     z                       ; Fc=0: xor a of Is_Free
.next:          ld      a, (Num)
                inc     a
                jr      nz, .loop
.fail:          scf
                ret

;  write the record of channel IX into a free sector, A = 2 if it is
;  the last one (MDR-FLUSH); Fc=1 if the cartridge is full
;
;  A channel opened for writing fills a 512-byte buffer of its own
;  (C_BUF); the sector is written only when the buffer is full and one
;  more byte comes, or at CLOSE #.  Only then is it known whether the
;  record is the last one (RECFLG bit 1, A = 2).  The header of the
;  sector (HDFLAG..HDCHK) is the cartridge's and stays as it is.
Flush:
                ld      (Flg), a
                call    F_Free
                ret     c
                call    Sec_IY
                ld      a, (Flg)
                ld      (iy + 15), a            ; RECFLG: PRINT, maybe EOF
                ld      a, (ix + C_REC)
                ld      (iy + 16), a
                ld      a, (ix + C_POS)
                ld      (iy + 17), a
                ld      a, (ix + C_POS + 1)
                ld      (iy + 18), a
                push    ix
                pop     hl
                inc     hl
                push    iy
                pop     de
                ld      a, e                    ; DE += 19, as in the
                add     a, 19                   ; trampoline
                ld      e, a
                adc     a, d
                sub     e
                ld      d, a
                ld      bc, 10
                ldir                            ; RECNAM
                inc     de                      ; past DESCHK: DATA
                ld      l, (ix + C_BUF)
                ld      h, (ix + C_BUF + 1)
                ld      c, (ix + C_POS)
                ld      b, (ix + C_POS + 1)
                ld      a, b
                or      c
                jr      z, .zero                ; ldir with BC=0: 65536!
                ldir
.zero:          ld      hl, 512                 ; the rest of DATA erased
                ld      c, (ix + C_POS)
                ld      b, (ix + C_POS + 1)
                and     a
                sbc     hl, bc
.erase:         ld      a, h
                or      l
                jr      z, .sums
                xor     a
                ld      (de), a
                inc     de
                dec     hl
                jr      .erase
.sums:          push    iy
                pop     hl
                ld      bc, 30
                add     hl, bc
                ld      bc, 512
                call    Sum
                ld      (hl), a                 ; DCHK
                call    Desc_Sum
                inc     (ix + C_REC)
                xor     a
                ld      (ix + C_POS), a
                ld      (ix + C_POS + 1), a
                call    Set_Dirty
                and     a
                ret

;  DESCHK of sector IY
;  (after any change to RECFLG..RECNAM, or the sector reads as bad)
Desc_Sum:
                push    iy
                pop     hl
                ld      bc, 15
                add     hl, bc
                ld      bc, 14
                call    Sum
                ld      (hl), a
                ret

;  A = A + D modulo 255, A and the result in 0..254
;
;  For the update mode: when one data byte changes from old to new,
;  the checksum need not be summed again over 512 bytes.
;      new DCHK = DCHK - old + new   (modulo 255)
;  and -old is 255 - old modulo 255, which is cpl of old: two Add255.
Add255:
                add     a, d
                adc     a, 0                    ; 256 is 1
                cp      255
                ret     nz
                xor     a
                ret

;  a new empty last record A of the file of channel IX, in a free
;  sector, and the channel on it; Fc=1 if the cartridge is full
;  (update mode only: its records are written in the sector at once,
;  with no buffer)
New_Rec:
                ld      (Want), a
                call    F_Free
                ret     c
                push    af
                call    Sec_IY
                ld      (iy + 15), 2            ; RECFLG: PRINT, EOF
                ld      a, (Want)
                ld      (iy + 16), a
                xor     a
                ld      (iy + 17), a
                ld      (iy + 18), a
                push    ix
                pop     hl
                inc     hl
                push    iy
                pop     de
                ld      a, e
                add     a, 19
                ld      e, a
                adc     a, d
                sub     e
                ld      d, a
                ld      bc, 10
                ldir                            ; RECNAM
                inc     de                      ; DATA and DCHK: zero
                ld      h, d                    ; (513 zeros: the sum
                ld      l, e                    ; of zeros is zero, so
                ld      (hl), 0                 ; DCHK is right too)
                inc     de
                ld      bc, 512
                ldir
                call    Desc_Sum
                pop     af
                call    Load_Rec
                ld      a, (Want)
                ld      (ix + C_REC), a
                call    Set_Dirty
                and     a
                ret

;  ______________________________________________________________________
;
;  channels
;
;  [API] after OPEN #, NextBASIC passes the handle the driver returned
;  in D, and for PRINT # the byte in E.  Every channel call starts with
;  Chan, to turn D into IX.

;  IX = channel D (1..4), open; Fc=1 if not.  BC changed
Chan:
                ld      a, d
                dec     a
                cp      NCHAN
                ccf                             ; Fc=1 if not 0..3
                ret     c
                rrca                            ; A < 4: three right
                rrca                            ; rotations are five
                rrca                            ; to the left: * 32
                ld      c, a                    ; DE kept: E is the byte
                ld      b, 0
                ld      ix, Chans
                add     ix, bc
                ld      a, (ix + C_MODE)
                and     a
                ret     nz                      ; Fc=0
                scf
                ret

;  the record IY, sector A, becomes the one channel IX reads
Load_Rec:
                ld      (ix + C_IDX), a
                xor     a
                ld      (ix + C_POS), a
                ld      (ix + C_POS + 1), a
                ld      a, (iy + 17)
                ld      (ix + C_LEN), a
                ld      a, (iy + 18)
                and     3                       ; never past 1023
                ld      (ix + C_LEN + 1), a
                ld      a, (iy + 15)
                and     2
                ld      (ix + C_EOF), a
                ret

;  one byte more read or written
;  (a 24-bit counter: the carry goes on only when a byte wraps to 0)
Inc_Tot:
                inc     (ix + C_TOT)
                ret     nz
                inc     (ix + C_TOT + 1)
                ret     nz
                inc     (ix + C_TOT + 2)
                ret

;  $f9: OPEN #n,"D>M>name", or "D>M>U>name" for update
;
;  The steps: a cartridge is there; the name is valid (and "U>" says
;  update); a channel is free; no other channel is in the way; then,
;  record 0 of the name decides: there, read (or update); not there,
;  write (or update a new empty file).  [API] The answer is the handle
;  in A, with Fc=0: NextBASIC keeps it and passes it back in D.
Open:
                call    Inserted
                ld      a, E_NOCART
                jp      nz, Fail
                ld      ix, (Res_Ptr)
                ld      c, (ix + R_LEN)
                ld      b, 0                    ; B = 3: update
                ld      a, c
                cp      2
                jr      c, .plain
                cp      13
                jr      nc, .plain
                ld      a, (ix + R_NAME + 1)
                cp      '>'
                jr      nz, .plain
                ld      a, (ix + R_NAME)
                and     $DF                     ; bit 5 off: upper case
                cp      'U'
                jr      nz, .badname
                ld      b, 3
                dec     c
                dec     c
.plain:         ld      a, c
                and     a
                jr      z, .badname
                cp      11
                jr      c, .name
.badname:       ld      a, E_NAME
                jp      Fail
.name:          ld      (NLen), a
                ld      a, b
                ld      (Req), a
                ld      ix, Chans               ; a closed channel
                ld      de, C_SIZE
                ld      b, NCHAN
.free:          ld      a, (ix + C_MODE)
                and     a
                jr      z, .got
                add     ix, de
                djnz    .free
                ld      a, E_NOCHAN
                jp      Fail
.got:           ld      a, NCHAN + 1            ; B counted down from
                sub     b                       ; NCHAN: handle 1..4
                ld      (Hnd), a
                push    ix                      ; the name, blank padded
                pop     de
                inc     de
                ld      h, d
                ld      l, e
                ld      b, 10
.blank:         ld      (hl), ' '
                inc     hl
                djnz    .blank
                ld      hl, (Res_Ptr)
                ld      bc, R_NAME
                add     hl, bc
                ld      a, (Req)
                and     a
                jr      z, .nopre
                inc     hl                      ; past "U>"
                inc     hl
.nopre:         ld      a, (NLen)
                ld      c, a
                ldir
                ; the name must not be written or updated by another
                ; channel, nor read when updating
                ; (two writers on one name would interleave records; a
                ; reader would see an update half done)
                ld      iy, Chans
                ld      b, NCHAN
.other:         ld      a, (iy + C_MODE)
                and     a
                jr      z, .onext
                cp      1
                jr      nz, .clash
                ld      a, (Req)
                and     a
                jr      z, .onext
.clash:         push    bc
                push    iy
                ; Name_Is compares IY+19 (a sector) with IX+1: point IY
                ; 19 bytes before the name of the other channel, and
                ; the same routine compares two channels
                ld      de, C_NAME              ; Name_Is wants a sector:
                add     iy, de                  ; IY+19 = the name there
                ld      de, -19
                add     iy, de
                call    Name_Is
                pop     iy
                pop     bc
                ld      a, E_INUSE
                jp      z, Fail
.onext:         ld      de, C_SIZE
                add     iy, de
                djnz    .other
                ld      a, (Req)
                and     a
                call    nz, Writable
                jp      c, Fail
                ; read (or update) if record 0 is there
                xor     a
                call    Find_Rec
                jr      c, .write
                bit     2, (iy + 15)
                ld      a, E_TYPE
                jp      nz, Fail
                ld      a, (Cur)
                call    Load_Rec
                xor     a
                ld      (ix + C_REC), a
                ld      a, (Max_H)
                ld      (ix + C_HEAD), a
                ld      a, (Req)
                and     a
                jr      nz, .done               ; 3: update
                inc     a                       ; 1: read
                jr      .done
.write:         call    Any_Name
                ld      a, E_DAMAGED
                jp      z, Fail
                call    Writable
                jp      c, Fail
                call    Count
                ld      a, e
                inc     a
                call    Have_Free               ; one for each writer
                ld      a, E_FULL
                jp      c, Fail
                ld      a, (Max_H)
                ld      (ix + C_HEAD), a
                ld      a, (Req)
                and     a
                jr      z, .new
                xor     a                       ; update: an empty file
                call    New_Rec
                ld      a, E_FULL
                jp      c, Fail
                ld      a, 3
                jr      .done
.new:           xor     a
                ld      (ix + C_REC), a
                ld      (ix + C_POS), a
                ld      (ix + C_POS + 1), a
                ld      a, (Hnd)                ; Bufs + 512 * (handle-1)
                dec     a
                add     a, a                    ; 512 = 2 * 256: only
                add     a, high Bufs            ; the high byte moves
                ld      (ix + C_BUF + 1), a
                ld      (ix + C_BUF), low Bufs
                ld      a, 2                    ; 2: write
.done:          ld      (ix + C_MODE), a
                xor     a
                ld      (ix + C_TOT), a
                ld      (ix + C_TOT + 1), a
                ld      (ix + C_TOT + 2), a
                ld      a, (Hnd)
                and     a
                ret

;  Fc=0 if the cartridge may be written, and Build_Map done; Fc=1,
;  A = E_WPROT if it is write protected
Writable:
                call    CB_Map
                ld      a, (WPROT)
                and     a
                ld      a, E_WPROT
                scf
                ret     nz
                call    Build_Map
                and     a
                ret

;  $fa: CLOSE #; the last record of a file being written, even empty.
;  A channel already closed is no error, so that BASIC can let go.
;  (The buffer may hold 512 bytes, written as the last record, or none
;  at all: an empty file is one record of 0 bytes, marked EOF)
Close:
                call    Chan
                jr      c, .ok
                ld      a, (ix + C_MODE)
                cp      2
                jr      nz, .shut
                ld      a, 2
                call    Flush                   ; cannot fail: reserved
.shut:          ld      (ix + C_MODE), 0
.ok:            xor     a
                ret

;  $fb: PRINT #, the byte E
;  [API] one call per byte, D = handle, E = the byte
Output:
                call    Chan
                ld      a, E_HANDLE
                jp      c, Fail
                ld      a, (ix + C_MODE)
                cp      3
                jp      z, Out_Upd
                cp      2
                ld      a, E_WRITE
                jp      nz, Fail
                ld      a, (ix + C_POS + 1)
                cp      2                       ; 512 held: write them
                jr      nz, .put
                push    de
                call    Count
                ld      a, e
                inc     a
                call    Have_Free               ; and still one each
                pop     de
                ld      a, E_FULL
                jp      c, Fail
                push    de
                xor     a
                call    Flush
                pop     de
.put:           ld      l, (ix + C_BUF)
                ld      h, (ix + C_BUF + 1)
                ld      c, (ix + C_POS)
                ld      b, (ix + C_POS + 1)
                add     hl, bc
                ld      (hl), e
                inc     bc
                ld      (ix + C_POS), c
                ld      (ix + C_POS + 1), b
                call    Inc_Tot
                xor     a
                ret

;  PRINT # while updating: the byte E in place, in the sector itself
;
;  Three cases, by where the position is:
;   - inside the record: overwrite (or, at RECLEN, append) the byte
;   - at the end of a full record that is not the last: go on to the
;     next record of the file, then as above
;   - at the end of the last record, full: it stops being the last,
;     a new empty last record is chained after it, then as above
;  Every change keeps DCHK and DESCHK right, so the image is a valid
;  cartridge after each byte, not only at CLOSE #.
Out_Upd:
                ld      a, (ix + C_POS + 1)
                cp      2
                jr      nz, .put                ; inside this record
                ld      a, (ix + C_EOF)
                and     a
                jr      nz, .extend
                push    de                      ; on to the next record
                ld      a, (ix + C_REC)
                inc     a
                call    Find_Rec
                jr      c, .lost
                call    Load_Rec
                ld      a, (Want)
                ld      (ix + C_REC), a
                pop     de
                jr      .put
.lost:          pop     de
                ld      a, E_DAMAGED
                jp      Fail
.extend:        push    de                      ; past the last record
                call    Count
                ld      a, e
                inc     a
                call    Have_Free               ; still one each writer
                ld      a, E_FULL
                jr      c, .full
                ld      a, (ix + C_IDX)
                call    Sec_IY
                res     1, (iy + 15)            ; no longer the last
                call    Desc_Sum
                ld      a, (ix + C_REC)
                inc     a
                call    New_Rec
                ld      a, E_FULL
.full:          pop     de
                jp      c, Fail
.put:           push    de
                call    Set_Dirty
                ld      a, (ix + C_IDX)
                call    Sec_IY
                pop     de
                push    iy
                pop     hl
                ld      bc, 30
                add     hl, bc
                ld      c, (ix + C_POS)
                ld      b, (ix + C_POS + 1)
                add     hl, bc
                ld      a, (hl)
                ld      (hl), e
                cpl
                ld      d, a                    ; 255 - old
                push    iy
                pop     hl
                ld      bc, 542
                add     hl, bc
                ld      a, (hl)
                call    Add255
                ld      d, e
                call    Add255                  ; + new
                ld      (hl), a                 ; DCHK
                ld      l, (ix + C_POS)
                ld      h, (ix + C_POS + 1)
                ld      e, (ix + C_LEN)
                ld      d, (ix + C_LEN + 1)
                and     a
                sbc     hl, de
                jr      nz, .moved              ; over an old byte
                inc     de                      ; a new byte: RECLEN + 1
                ld      (ix + C_LEN), e
                ld      (ix + C_LEN + 1), d
                ld      (iy + 17), e
                ld      (iy + 18), d
                call    Desc_Sum
.moved:         inc     (ix + C_POS)
                jr      nz, .nc
                inc     (ix + C_POS + 1)
.nc:            call    Inc_Tot
                xor     a
                ret

;  $fc: INPUT #, INKEY$ #: A = the next byte; A=$fe Fc=1 at the end
;  [API] Fc=1 with A=$fe is "End of file", with A=$ff "no byte yet,
;  call again" (for a device that waits), with any other A "Invalid
;  I/O device": that is why Fail answers A=0, never $ff
Input:
                call    Chan
                ld      a, E_HANDLE
                jp      c, Fail
                ld      a, (ix + C_MODE)
                cp      2
                ld      a, E_READ
                jp      z, Fail
.loop:          ld      l, (ix + C_POS)         ; POS < LEN: a byte here
                ld      h, (ix + C_POS + 1)
                ld      e, (ix + C_LEN)
                ld      d, (ix + C_LEN + 1)
                and     a
                sbc     hl, de
                jr      nc, .next
                ld      a, (ix + C_IDX)
                call    Sec
                ld      c, (ix + C_POS)
                ld      b, (ix + C_POS + 1)
                add     hl, bc
                ld      bc, 30
                add     hl, bc
                inc     (ix + C_POS)
                jr      nz, .nc
                inc     (ix + C_POS + 1)
.nc:            call    Inc_Tot
                ld      a, (hl)
                and     a                       ; Fc=0
                ret
.next:          ld      a, (ix + C_EOF)         ; record done: the next
                and     a                       ; one, unless the last
                jp      nz, Eof
                ld      a, (ix + C_REC)
                inc     a
                call    Find_Rec
                jr      c, .lost
                call    Load_Rec
                ld      a, (Want)
                ld      (ix + C_REC), a
                jr      .loop
.lost:          ld      (ix + C_EOF), 2         ; a record is missing
Eof:            ld      a, $fe
                scf
                ret

;  $fd: RETURN #: DEHL = the bytes read or written so far
;  [API] a 32-bit answer in DEHL; 24 bits are plenty here (D = 0)
Get_Ptr:
                call    Chan
                ld      a, E_HANDLE
                jp      c, Fail
Tot_Out:
                ld      l, (ix + C_TOT)
                ld      h, (ix + C_TOT + 1)
                ld      e, (ix + C_TOT + 2)
                ld      d, 0
                xor     a
                ret

;  $ff: DIM #: DEHL = the size of the file (updating too); while
;  writing, what is written so far
;  (the size is the sum of RECLEN over the sectors of the name: the
;  order of the records does not matter for a sum)
;  On a file with a lost record this is more than can be read, since
;  Input and Set_Ptr stop at the hole.  Kept so on purpose (author,
;  2026-12-24): at the end of the file, RETURN # less than DIM # is the
;  only sign of the damage a program gets.  A lost LAST record does not
;  show: nothing after it is left to be counted
Get_Size:
                call    Chan
                ld      a, E_HANDLE
                jp      c, Fail
                ld      a, (ix + C_MODE)
                cp      2
                jr      z, Tot_Out
                ld      hl, 0                   ; MDR-SIZE
                ld      (Acc), hl
                xor     a
                ld      (Acc + 2), a
.loop:          ld      (Cur), a
                call    Sec_IY
                call    Name_Is
                jr      nz, .next
                call    Is_Used
                jr      nz, .next
                ld      hl, (Acc)
                ld      e, (iy + 17)
                ld      d, (iy + 18)
                add     hl, de
                ld      (Acc), hl
                jr      nc, .next
                ld      hl, Acc + 2
                inc     (hl)
.next:          ld      a, (Cur)
                inc     a
                cp      NSECT
                jr      c, .loop
                ld      hl, (Acc)
                ld      a, (Acc + 2)
                ld      e, a
                ld      d, 0
                xor     a
                ret

;  $fe: GO TO #: the next byte read (or written, updating) is byte
;  IXHL of the file; not while writing.  Past the end: A=$fe Fc=1, and
;  the pointer at the end
;
;  [API] the position comes in IXHL: the trampoline saved IX at
;  Res + R_IXO before taking IX for itself.  The walk: from record 0,
;  while the target T is past this record, T -= RECLEN, Acc += RECLEN,
;  and on to the next record; then the position in the record is T.
Set_Ptr:
                ld      (Tgt), hl
                call    Chan
                ld      a, E_HANDLE
                jp      c, Fail
                ld      a, (ix + C_MODE)
                cp      2
                ld      a, E_READ
                jp      z, Fail
                ld      hl, (Res_Ptr)
                ld      bc, R_IXO
                add     hl, bc
                ld      a, (hl)                 ; IXL: bits 16-23
                ld      (Tgt + 2), a
                inc     hl
                ld      a, (hl)                 ; IXH: bits 24-31, none
                and     a
                jp      nz, Eof
                xor     a                       ; from record 0
                call    Find_Rec
                jp      c, Eof
                call    Load_Rec
                xor     a
                ld      (ix + C_REC), a
                ld      (Acc), a                ; bytes before the record
                ld      (Acc + 1), a
                ld      (Acc + 2), a
.loop:          ld      a, (Tgt + 2)            ; T <= LEN: there
                and     a
                jr      nz, .skip
                ld      hl, (Tgt)
                ld      e, (ix + C_LEN)
                ld      d, (ix + C_LEN + 1)
                and     a
                sbc     hl, de
                jr      z, .here                ; z or c: T <= LEN
                jr      c, .here
.skip:          ld      a, (ix + C_EOF)
                and     a
                jr      nz, .end
                ld      a, (ix + C_REC)
                inc     a
                call    Find_Rec
                jr      c, .lost
                push    af
                ld      hl, (Tgt)               ; T -= LEN
                ld      e, (ix + C_LEN)
                ld      d, (ix + C_LEN + 1)
                and     a
                sbc     hl, de
                ld      (Tgt), hl
                jr      nc, .nb
                ld      hl, Tgt + 2
                dec     (hl)
.nb:            ld      hl, (Acc)               ; A += LEN
                add     hl, de
                ld      (Acc), hl
                jr      nc, .na
                ld      hl, Acc + 2
                inc     (hl)
.na:            pop     af
                call    Load_Rec
                ld      a, (Want)
                ld      (ix + C_REC), a
                jr      .loop
.lost:          ld      (ix + C_EOF), 2         ; a record is missing
.end:           ld      e, (ix + C_LEN)         ; at the end
                ld      d, (ix + C_LEN + 1)
                call    .at
                jp      Eof
.here:          ld      de, (Tgt)
                call    .at
                xor     a
                ret
.at:            ld      (ix + C_POS), e         ; position DE, total A+DE
                ld      (ix + C_POS + 1), d
                ld      hl, (Acc)
                add     hl, de
                ld      (ix + C_TOT), l
                ld      (ix + C_TOT + 1), h
                ld      a, (Acc + 2)
                adc     a, 0
                ld      (ix + C_TOT + 2), a
                ret

Code_End:
                ENT
                ; the rest of the record of page 0: its one patch
                dw      Res + R_PAGES           ; page 0: its patch
                ; the 17 pages of the image: nothing preloaded
                ; (one record each: 1 patch, 0 bytes, the patch offset:
                ; DUP repeats the block, k counts the pages)
k               =       0               ; no "DUP n, k": SjASMPlus 1.18
                DUP     NPAGES - 1
                db      1
                dw      0
                dw      Res + R_PAGES + k + 1
k               =       k + 1
                EDUP
                OUTEND

;  ______________________________________________________________________
;
;  the variables of the code page, past what is preloaded (zeroed by
;  .install)
;
;  [API] "remaining space will be erased to zeroes": the variables need
;  no bytes in the file, only addresses, given here with EQU.  Map
;  starts on a 256-byte boundary ((x + 255) & $FF00 rounds up), so
;  that H = high Map, L = n addresses entry n (Build_Map, Free_Num);
;  Chans is rounded up too, though the code does not rely on it.  The
;  ASSERT stops the build if the page overflows.

Map             equ     (Code_End + 255) & $FF00        ; 256 bytes
Pg              equ     Map + 256                       ; 18 page ids
Res_Ptr         equ     Pg + NPAGES
Last_Err        equ     Res_Ptr + 2
Max_H           equ     Last_Err + 1
Cur             equ     Max_H + 1
Want            equ     Cur + 1
Head            equ     Want + 1
Need            equ     Head + 1
Num             equ     Need + 1
Flg             equ     Num + 1
Hnd             equ     Flg + 1
Acc             equ     Hnd + 1                         ; 3 bytes
Tgt             equ     Acc + 3                         ; 3 bytes
Req             equ     Tgt + 3                         ; 3: update
NLen            equ     Req + 1
Chans           equ     (NLen + 1 + 255) & $FF00        ; 4 x 32
Bufs            equ     Chans + 256                     ; 4 x 512
Area_End        equ     Bufs + 512 * NCHAN

                ASSERT  Area_End <= $E000
                DISPLAY "mdr.drv: driver ", /D, Drv_End - Drv_Start, " bytes"
                DISPLAY "mdr.drv: code page ", /D, Code_End - Code_Start
                DISPLAY "mdr.drv: free in page 0 ", /D, $E000 - Area_End
