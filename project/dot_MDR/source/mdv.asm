;  ______________________________________________________________________
;
;  mdv.asm  --  .MDV  dot-command for NextZXOS: the hand that puts a
;  cartridge image into the Microdrive driver (mdr.drv) and takes it out
;
;  v-Forth 1.8 companion tool - 2026-12-04
;  MIT License (c) 1990-2026 Matteo Vitturi
;
;      .mdv                    what is inserted, channels open, last error
;      .mdv insert M2.MDR      the image into the pages of the driver
;      .mdv eject              written back to the SD card if changed
;      .mdv discard            taken out, the changes lost
;
;  The driver (project/drv_MDR/source/mdr_drv.asm) can reach no file:
;  the whole image (137923 bytes) lives in its pages 1..17, which this
;  dot maps one at a time on MMU5 ($A000), or on MMU6 when BASIC's stack
;  is there, and fills or empties with F_READ / F_WRITE.  The page ids
;  come from the driver (call B=1), the channels open from call B=2.
;  The control block, at $1C00 of page 17, says what is inserted:
;  "MDRV", the flag "changed" set by the driver, the full path of the
;  file (F_GETCWD of the name given, plus the name), so that eject
;  finds it from any directory.
;
;  Insert and eject are refused while a channel is open; insert is
;  refused over a changed cartridge (eject or discard it first).
;  Plan: planners/MDR-CHANNEL-PLAN.md.
;
;  Build (from project/dot_MDR):
;      sjasmplus --zxnext --lst=list/mdv.lst source/mdv.asm
;  -> output/mdv, to be copied to C:/DOT/MDV
;  ______________________________________________________________________
;
;  HOW TO READ THIS LISTING
;
;  Read it with mdr_drv.asm at hand: the two programs share the pages
;  of the driver, and each does what the other cannot.  The driver
;  answers OPEN #, PRINT #, INPUT # but cannot open a file; a dot-
;  command can open files (the esxDOS-compatible API, rst $08) but
;  lives only while it runs.  So the dot moves the image between the
;  SD card and the pages, and leaves a note for the driver, the control
;  block; then it ends, and the driver works on the pages alone.
;
;  The reference is the official "NextZXOS and esxDOS APIs" (in this
;  repo as doc/NextZXOS_and_esxDOS_APIs.md), section "Dot commands" and
;  the hooks used here: F_OPEN, F_READ, F_WRITE, F_CLOSE, F_GETCWD,
;  M_DRVAPI.  The comments marked [API] repeat what it says.
;
;  [API] A dot-command, in short:
;   - it is assembled at $2000 and loaded into DivMMC RAM, 8K at most
;   - on entry HL points to the arguments (0 if none), which end with
;     $00, $0D or ':' (a ':' inside quotes does not end them; this dot
;     takes no quoted argument, so it does not look for quotes)
;   - it ends with ret: Fc=0 success; Fc=1 with A=0 and HL = a message
;     whose last character has bit 7 set, a custom error report
;   - rst $08, db hook: the esxDOS-compatible calls; from a dot, the
;     address the documentation puts in IX goes in HL.  This code puts
;     it in both, so the call is right either way
;   - rst $10: print the character in A with the 48K ROM, on the
;     current stream
;
;  The flow of every verb:
;   Start -> parse the verb -> Insert / Eject / Show
;     -> ask the driver (M_DRVAPI) for its state and its page ids
;     -> map the pages one at a time in a window, read or write them
;     -> Done (Fc=0)   or, at any depth, Fail (Fc=1, HL = message)
;   Both go through Restore: the file closed, the window's page put
;   back as BASIC had it.
;  ______________________________________________________________________

                DEVICE  ZXSPECTRUMNEXT  ; SAVEBIN needs a device

DRV_ID          equ     'M'
IMAGE           equ     254 * 543 + 1   ; 137923
LAST            equ     IMAGE - 16 * $2000      ; bytes in page 17: 6851
CB_OFF          equ     $1C00           ; control block in page 17
CB_DIRTY        equ     4               ; (offsets in the control block,
CB_PATH         equ     8               ; the same as CB_* in the driver)

; esxDOS-compatible hooks: rst $08 followed by one of these bytes
F_OPEN          equ     $9A
F_CLOSE         equ     $9B
F_READ          equ     $9D
F_WRITE         equ     $9E
F_GETCWD        equ     $A8
M_DRVAPI        equ     $92

                org     $2000           ; [API] where a dot always runs

;  ______________________________________________________________________
;
;  entry: HL = the arguments, ended by $0D, ':' or $00 (0 if none)

Start:
                ; SP kept, so that Fail can return from any depth of
                ; calls by putting it back; IX kept, as it is used for
                ; the hook parameters and given back as found
                ld      (Saved_SP), sp
                ld      (Saved_IX), ix
                ; the variables live past the code and are not in the
                ; file: what Restore reads must be set before anything
                ; can fail
                ld      a, $FF
                ld      (Handle), a
                xor     a
                ld      (Slot_Reg), a           ; no page mapped yet
                ld      a, h
                or      l
                jr      z, .none
                ld      de, Word
                call    Get_Word
                jr      nz, .verb
.none:          jp      Show
.verb:          push    hl
                ld      de, Txt_Insert
                call    Is_Word
                pop     hl                      ; HL: past the verb, for
                jp      z, Insert               ; the file name
                ld      de, Txt_Eject
                call    Is_Word
                ld      a, 0                    ; ld, not xor: the flags
                jp      z, Eject                ; of Is_Word must survive
                ld      de, Txt_Discard
                call    Is_Word
                ld      a, 1
                jp      z, Eject
Usage:
                ld      hl, Err_Usage
;  give up: the file closed, the page put back, message at HL
Fail:
                push    hl
                call    Restore
                pop     hl
                ld      sp, (Saved_SP)
                ld      ix, (Saved_IX)
                xor     a                       ; A=0, Fc=1: HL is the text
                scf
                ret

Done:
                call    Restore
                ld      ix, (Saved_IX)
                xor     a
                ret

;  close the file and put back the page of the slot
;  (safe to call twice: Handle $FF means no file, Slot_Reg 0 no page)
Restore:
                ld      a, (Handle)
                inc     a                       ; $FF + 1 = 0: no file
                jr      z, .page
                dec     a
                rst     $08
                db      F_CLOSE
                ld      a, $FF
                ld      (Handle), a
.page:          ld      a, (Slot_Reg)
                and     a
                ret     z
                ld      a, (Saved_Page)
                call    Map
                xor     a
                ld      (Slot_Reg), a
                ret

;  ______________________________________________________________________
;
;  command line

;  copy the next blank-delimited word at HL into a z-string at DE,
;  63 bytes at most; HL left past it.  Z if there was none.
;  (a z-string ends with a 0 byte, the form the hooks want for names)
Get_Word:
                ld      a, (hl)
                cp      ' '
                jr      nz, .start
                inc     hl
                jr      Get_Word
.start:         ld      b, 63
                ld      c, 0                    ; C counts the bytes
.loop:          ld      a, (hl)
                call    Word_End
                jr      z, .done
                ld      (de), a
                inc     de
                inc     hl
                inc     c
                djnz    .loop
.done:          xor     a
                ld      (de), a
                ld      a, c
                and     a
                ret

;  Z if A ends a word
Word_End:
                and     a
                ret     z
                cp      ' '
                ret     z
                cp      $0D
                ret     z
                cp      ':'
                ret

;  Z if Word is the z-string at DE, letters in either case
;  (or $20 sets bit 5: a capital becomes small, a small stays small.
;  It would also merge some symbols, harmless for three verbs)
Is_Word:
                ld      hl, Word
.loop:          ld      a, (hl)
                or      $20
                ld      c, a
                ld      a, (de)
                or      $20
                cp      c
                ret     nz
                ld      a, (de)                 ; equal up to the 0 of
                and     a                       ; the verb: the same word
                ret     z
                inc     hl
                inc     de
                jr      .loop

;  ______________________________________________________________________
;
;  the driver

;  B = call, E = parameter -> the driver's registers; Fail if absent
;
;  [API] M_DRVAPI: C = the driver id, B = the call, DE and HL as the
;  driver wants them.  Fc=1 with A=0 means "driver not found"; with any
;  other A, the driver's own error.  (So the driver must never answer
;  these calls with A=0 and Fc=1: Get_Page and Status of mdr_drv.asm
;  do not)
Drv:
                ld      c, DRV_ID
                rst     $08
                db      M_DRVAPI
                ret     nc
                and     a
                ld      hl, Err_Driver
                jp      z, Fail                 ; A=0: not installed
                ld      hl, Err_Call
                jp      Fail

;  D = channels open, E = writing, C = last error
Drv_Status:
                ld      b, 2
                jr      Drv                     ; a jump: Drv's ret is ours

;  the 18 page ids into Pages; the slot chosen, its page saved
;
;  The window: one 8K slot where the pages of the driver are shown in
;  turn.  It must not be where the dot runs ($2000, MMU1), nor where
;  the stack is: the stack would vanish with the first page mapped.
;  BASIC's stack is usually high, under RAMTOP; MMU5 ($A000-$BFFF) is
;  taken unless the stack (64 bytes of room under SP) falls in it,
;  then MMU6 ($C000-$DFFF).
Get_Pages:
                ; DE, not E: Get_Page of the driver wants D = 0, and
                ; Show comes here with D = the channels open, left by
                ; Drv_Status.  With "ld e, 0" .mdv alone answered
                ; "mdr.drv error" whenever a channel was open (found
                ; headless, emu/test_mdr_drv.py, 2026-12-19; insert,
                ; eject and discard never saw it: they get here only
                ; with no channel open)
                ld      de, 0
.loop:          push    de
                ld      b, 1
                call    Drv                     ; E = the page id
                ld      a, e
                pop     de
                ld      hl, Pages
                ld      d, 0
                add     hl, de
                ld      (hl), a
                inc     e
                ld      a, e
                cp      18
                jr      c, .loop
                ; MMU5 ($A000) unless the stack is there: then MMU6
                ld      hl, -64
                add     hl, sp                  ; HL = SP - 64
                ld      a, h
                and     $E0                     ; the 8K slot of HL
                cp      $A0
                ld      a, $55                  ; NextReg of MMU5
                ld      h, $A0
                jr      nz, .slot
                inc     a                       ; NextReg of MMU6
                ld      h, $C0
.slot:          ld      l, 0
                ld      (Win), hl
                ; read the page BASIC has there, to put it back later.
                ; A NextReg is read through two ports: its number out
                ; to $243B, the value in from $253B
                ld      bc, $243B
                out     (c), a
                inc     b
                in      e, (c)
                ld      (Slot_Reg), a
                ld      a, e
                ld      (Saved_Page), a
                ret

;  map page A on the slot
;  (nextreg wants the register number written in the instruction; here
;  it is a variable, $55 or $56, so the two ports again, this time to
;  write)
Map:
                ld      e, a
                ld      a, (Slot_Reg)
                ld      bc, $243B
                out     (c), a
                inc     b
                out     (c), e
                ret

;  map page n = A (0..17) of the driver
Map_N:
                ld      hl, Pages               ; HL = Pages + A
                add     a, l
                ld      l, a
                jr      nc, .nc
                inc     h
.nc:            ld      a, (hl)
                jr      Map

;  page 17 mapped, HL = the control block; Z if a cartridge is there
CB:
                ld      a, 17
                call    Map_N
                ld      hl, (Win)
                ld      bc, CB_OFF
                add     hl, bc
                push    hl
                ld      de, Txt_Magic
                ld      b, 4
.loop:          ld      a, (de)
                cp      (hl)
                jr      nz, .out
                inc     hl
                inc     de
                djnz    .loop
.out:           pop     hl                      ; pop keeps the flags
                ret

;  refuse while a channel is open
;  (the driver keeps, for each open channel, where it is in the image:
;  changing the image under it would corrupt the file it works on)
No_Channels:
                call    Drv_Status
                ld      a, d
                and     a
                ret     z
                ld      hl, Err_Open
                jp      Fail

;  ______________________________________________________________________
;
;  .mdv insert file
;
;  The steps: no channel open; no changed cartridge in the way; the
;  "MDRV" mark erased first, so that a failed insert leaves "no
;  cartridge" and never half an image; the full path worked out; the
;  file read page by page, checking it is exactly 137923 bytes; then
;  the control block written: "MDRV", not changed, the path.

Insert:
                ld      de, Fname
                call    Get_Word
                jp      z, Usage
                call    No_Channels
                call    Get_Pages
                call    CB
                jr      nz, .empty
                ld      bc, CB_DIRTY
                add     hl, bc
                ld      a, (hl)
                and     a
                ld      hl, Err_Dirty
                jp      nz, Fail
.empty:         call    CB                      ; nothing inserted, now
                xor     a
                ld      (hl), a
                ; the full path: the directory of the name, then the name
                ; [API] F_GETCWD with A=$FF gives the directory that
                ; a file name in DE refers to, drive and all: "M2.MDR"
                ; gives the current one, "d:/x/M2.MDR" gives d:/x/.
                ; Eject may run from another directory: it needs it all
                ld      hl, Path
                push    hl
                pop     ix
                ld      de, Fname
                ld      a, $FF                  ; the directory of DE
                rst     $08
                db      F_GETCWD
                jr      nc, .dir
                xor     a
                ld      (Path), a               ; no directory: as given
.dir:           ld      hl, Path                ; find the end of Path:
                xor     a                       ; cpir looks for A=0,
                ld      bc, 0                   ; BC=0 means no limit
                cpir                            ; past the 0
                dec     hl
                ld      a, l
                cp      low Path
                jr      z, .base                ; empty
                dec     hl                      ; ends with '/'? if not,
                ld      a, (hl)                 ; add one
                inc     hl
                cp      '/'
                jr      z, .base
                ld      (hl), '/'
                inc     hl
.base:          ex      de, hl                  ; the name past / \ :
                ; BC remembers the byte after the last separator: the
                ; name without the directory part, already in Path
                ld      hl, Fname
                ld      b, h
                ld      c, l
.scan:          ld      a, (hl)
                and     a
                jr      z, .copy
                inc     hl
                cp      '/'
                jr      z, .cut
                cp      $5C                     ; backslash
                jr      z, .cut
                cp      ':'
                jr      nz, .scan
.cut:           ld      b, h
                ld      c, l
                jr      .scan
.copy:          ld      h, b
                ld      l, c
.cp:            ld      a, (hl)                 ; copy up to and with
                ld      (de), a                 ; the 0
                inc     hl
                inc     de
                and     a
                jr      nz, .cp
                ; the image, page by page
                ; (pages 1..17 of the driver; Pg_N = 0..16 counts them)
                ld      hl, Fname
                ld      b, $01                  ; read
                call    Open
                ld      hl, Err_Cannot
                jp      c, Fail
                xor     a
.page:          ld      (Pg_N), a
                inc     a
                call    Map_N
                call    Count_Of
                ld      a, (Handle)
                ld      hl, (Win)
                push    hl
                pop     ix
                push    bc
                rst     $08
                db      F_READ                  ; [API] DE = bytes read
                pop     bc
                ld      hl, Err_Read
                jp      c, Fail
                ex      de, hl                  ; fewer than asked: the
                and     a                       ; file is too short
                sbc     hl, bc
                ld      hl, Err_Size
                jp      nz, Fail
                ld      a, (Pg_N)
                inc     a
                cp      17
                jr      c, .page
                ; one more byte must NOT come: else the file is too long.
                ; Read into page 17 just past the image, where nothing
                ; lives (the control block is further on, at $1C00)
                ld      hl, (Win)               ; and not one byte more
                ld      bc, LAST
                add     hl, bc
                push    hl
                pop     ix
                ld      bc, 1
                ld      a, (Handle)
                rst     $08
                db      F_READ
                ld      hl, Err_Read
                jp      c, Fail
                ld      a, d
                or      e
                ld      hl, Err_Size
                jp      nz, Fail
                ; inserted: the control block
                ; (written last: the driver sees "MDRV" only over an
                ; image that is all there)
                call    CB
                ex      de, hl
                ld      hl, Txt_Magic
                ld      bc, 4
                ldir
                xor     a
                ld      (de), a                 ; not changed
                ld      hl, CB_PATH - 4         ; DE = CB + 4 after the
                add     hl, de                  ; ldir: + 4 more is
                ex      de, hl                  ; CB + CB_PATH
                ld      hl, Path
                ld      bc, 256
                ldir
                call    Restore                 ; BASIC's page back
                ld      hl, Txt_Inserted        ; before printing
                call    Type_Z
                ld      hl, Path
                call    Type_Z
                call    Cr
                jp      Done

;  BC = the bytes of page Pg_N: 8192, LAST for the last one
;  (LAST includes the write-protect byte, the last of the image)
Count_Of:
                ld      bc, $2000
                ld      a, (Pg_N)
                cp      16
                ret     nz
                ld      bc, LAST
                ret

;  open the file HL with mode B
;  [API] F_OPEN: A = drive ('*' the default, unless the name has one),
;  name in HL (IX), B = mode: $01 read, $02 write, + $00 "only if it
;  exists".  DE points to an 8-byte +3DOS header, used only with mode
;  $40: a buffer is given all the same
Open:
                push    hl
                pop     ix
                ld      c, b
                ld      a, '*'
                ld      de, Hdr8
                rst     $08
                db      F_OPEN
                ret     c
                ld      (Handle), a             ; for Restore to close
                ret

;  ______________________________________________________________________
;
;  .mdv eject / .mdv discard (A = 1)
;
;  Eject writes the image back only if the driver marked it changed;
;  discard never does.  Both then erase the mark: no cartridge.
;  The file is opened "write, only if it exists" and written over from
;  the start: it has the same size, so nothing is left of the old one.

Eject:
                ld      (Discard), a
                call    No_Channels
                call    Get_Pages
                call    CB
                jr      z, .cart
                ld      hl, Err_Nocart
                jp      Fail
                ; the path is in page 17, which leaves the window as
                ; soon as page 1 is mapped: copy it into the dot first
.cart:          ld      de, Path                ; the path, before paging
                ld      bc, CB_PATH
                add     hl, bc
                ld      bc, 256
                ldir
                call    CB
                ld      bc, CB_DIRTY
                add     hl, bc
                ld      a, (hl)
                ld      (Dirty), a
                and     a
                jr      z, .out
                ld      a, (Discard)
                and     a
                jr      nz, .out
                ld      hl, Path
                ld      b, $02                  ; write, the file exists
                call    Open
                ld      hl, Err_Cannot
                jp      c, Fail
                xor     a
.page:          ld      (Pg_N), a
                inc     a
                call    Map_N
                call    Count_Of
                ld      a, (Handle)
                ld      hl, (Win)
                push    hl
                pop     ix
                push    bc
                rst     $08
                db      F_WRITE
                pop     bc
                ld      hl, Err_Write
                jp      c, Fail
                ex      de, hl                  ; all written, or the
                and     a                       ; card is full
                sbc     hl, bc
                ld      hl, Err_Write
                jp      nz, Fail
                ld      a, (Pg_N)
                inc     a
                cp      17
                jr      c, .page
                ; closed here, not by Restore, to see its error: the
                ; last bytes reach the card at F_CLOSE
                ld      a, (Handle)
                rst     $08
                db      F_CLOSE
                ld      hl, Err_Write
                jp      c, Fail
                ld      a, $FF
                ld      (Handle), a
.out:           call    CB                      ; taken out
                xor     a
                ld      (hl), a                 ; "MDRV" broken: enough
                ld      bc, CB_DIRTY
                add     hl, bc
                ld      (hl), a
                ld      hl, Txt_Ejected         ; the message: ejected,
                ld      a, (Dirty)              ; saved and ejected, or
                and     a                       ; changes lost
                jr      z, .say
                ld      hl, Txt_Saved
                ld      a, (Discard)
                and     a
                jr      z, .say
                ld      hl, Txt_Discarded
.say:           push    hl
                call    Restore
                pop     hl
                call    Type_Z
                ld      hl, Path
                call    Type_Z
                call    Cr
                jp      Done

;  ______________________________________________________________________
;
;  .mdv
;
;  The status: the cartridge and its path, "(changed)", the channels,
;  the last error of the driver in words.  As everywhere, what is in
;  the window is copied out and BASIC's page put back before printing:
;  rst $10 runs the ROM, which expects BASIC's memory as it left it.

Show:
                call    Drv_Status
                ld      (Chans), de
                ld      a, c
                ld      (Err_N), a
                call    Get_Pages
                call    CB
                jr      z, .cart
                call    Restore
                ld      hl, Txt_Nocart
                call    Type_Z
                jr      .chans
.cart:          push    hl
                ld      bc, CB_PATH
                add     hl, bc
                ld      de, Path
                ld      bc, 256
                ldir
                pop     hl
                ld      bc, CB_DIRTY
                add     hl, bc
                ld      a, (hl)
                push    af
                call    Restore                 ; the page back: print
                ld      hl, Txt_Cart
                call    Type_Z
                ld      hl, Path
                call    Type_Z
                pop     af
                and     a
                jr      z, .chans
                ld      hl, Txt_Changed
                call    Type_Z
.chans:         call    Restore
                call    Cr
                ld      a, (Chans + 1)          ; D: open, 0..4, one
                add     a, '0'                  ; digit is enough
                call    Emit
                ld      hl, Txt_Chans
                call    Type_Z
                ld      a, (Chans)              ; E: writing
                add     a, '0'
                call    Emit
                ld      hl, Txt_Writing
                call    Type_Z
                ld      a, (Err_N)
                and     a
                jr      z, .end
                cp      12                      ; E_* of the driver: 1..11
                jr      nc, .end
                ld      hl, Txt_Last
                call    Type_Z
                ld      a, (Err_N)
                ; the A-th of the z-strings in Txt_Errs: skip A-1 of
                ; them, each up to its 0, with cpir
                ld      hl, Txt_Errs            ; the A-th z-string
                ld      b, a
.skip:          dec     b
                jr      z, .type
                xor     a
                push    bc
                ld      bc, 0
                cpir
                pop     bc
                jr      .skip
.type:          call    Type_Z
                call    Cr
.end:           jp      Done

;  ______________________________________________________________________
;
;  output, on the current stream
;  [API] rst $10 prints A through the 48K ROM.  The ROM print routine
;  is free to use the registers: Emit keeps HL, BC and DE for its
;  callers (Type_Z walks a string in HL)

Emit:
                push    hl
                push    bc
                push    de
                rst     $10
                pop     de
                pop     bc
                pop     hl
                ret

Cr:
                ld      a, $0D
                jr      Emit

;  print the z-string at HL
Type_Z:
                ld      a, (hl)
                and     a
                ret     z
                call    Emit
                inc     hl
                jr      Type_Z

;  ______________________________________________________________________
;
;  texts
;
;  Two forms.  The texts printed by Type_Z end with a 0.  The error
;  reports (Err_*) end instead with bit 7 set on the last character
;  ('d' | $80): [API] that is how NextBASIC finds the end of a custom
;  error message returned with Fc=1, A=0, HL.

Txt_Insert:     db      "insert", 0
Txt_Eject:      db      "eject", 0
Txt_Discard:    db      "discard", 0
Txt_Magic:      db      "MDRV"
Txt_Inserted:   db      "Inserted ", 0
Txt_Ejected:    db      "Ejected ", 0
Txt_Saved:      db      "Saved and ejected ", 0
Txt_Discarded:  db      "Changes lost, ejected ", 0
Txt_Nocart:     db      "No cartridge", 0
Txt_Cart:       db      "Cartridge ", 0
Txt_Changed:    db      " (changed)", 0
Txt_Chans:      db      " channels open, ", 0
Txt_Writing:    db      " writing", $0D, 0
Txt_Last:       db      "Last error: ", 0
; the reasons, in the order of E_* in mdr_drv.asm: 1 to 11
Txt_Errs:       db      "No cartridge", 0
                db      "Bad file name", 0
                db      "Wrong file type", 0
                db      "Write protected", 0
                db      "Microdrive full", 0
                db      "File in use", 0
                db      "File damaged", 0
                db      "Too many channels", 0
                db      "Writing to a 'read' file", 0
                db      "Reading a 'write' file", 0
                db      "No such channel", 0

Err_Usage:      db      "Usage: .mdv [insert f|eject|discar", 'd' | $80
Err_Driver:     db      "mdr.drv not installe", 'd' | $80
Err_Call:       db      "mdr.drv erro", 'r' | $80
Err_Open:       db      "Close the channels firs", 't' | $80
Err_Dirty:      db      "Changed: eject or discard firs", 't' | $80
Err_Nocart:     db      "No cartridg", 'e' | $80
Err_Cannot:     db      "Cannot open the fil", 'e' | $80
Err_Read:       db      "Read erro", 'r' | $80
Err_Write:      db      "Write erro", 'r' | $80
Err_Size:       db      "Not a .MDR image (size", ')' | $80

Code_End:

;  ______________________________________________________________________
;
;  variables, not saved
;
;  Past Code_End, still in the 8K of the dot ($2000-$3FFF): SAVEBIN
;  stops at Code_End, so they take no room in the file, but they start
;  with whatever is in memory: Start sets the ones Restore reads, the
;  others are written before they are read.  The ASSERT stops the
;  build if they run past the 8K.

Saved_SP        equ     Code_End
Saved_IX        equ     Saved_SP + 2
Handle          equ     Saved_IX + 2
Slot_Reg        equ     Handle + 1      ; $55 or $56, 0 when not mapped
Saved_Page      equ     Slot_Reg + 1
Win             equ     Saved_Page + 1  ; $A000 or $C000
Pg_N            equ     Win + 2
Discard         equ     Pg_N + 1
Dirty           equ     Discard + 1
Chans           equ     Dirty + 1       ; E writing, D open
Err_N           equ     Chans + 2
Pages           equ     Err_N + 1       ; 18
Hdr8            equ     Pages + 18
Word            equ     Hdr8 + 8        ; 64
Fname           equ     Word + 64       ; 64
Path            equ     Fname + 64      ; 256 + room for the name
Area_End        equ     Path + 256 + 64

                DISPLAY ".mdv: code ", /D, Code_End - Start, " bytes"
                ASSERT  Area_End <= $4000

                ; the file: from Start to Code_End, nothing else
                SAVEBIN "output/mdv", Start, Code_End - Start
