;  ______________________________________________________________________
;
;  mdr.asm  --  .MDR  dot-command for NextZXOS
;
;  v-Forth 1.8 companion tool - build 2026-12-06
;  MIT License (c) 1990-2026 Matteo Vitturi
;
;  Everything lib/MDR.f does to a ZX Microdrive cartridge image, from
;  NextBASIC:
;
;      .mdr M2.MDR                          catalogue (= cat)
;      .mdr M2.MDR sectors                  sectors of each file
;      .mdr M2.MDR info                     one line per sector
;      .mdr M2.MDR get !Blocks BLK.TXT      a file to the SD card
;      .mdr M2.MDR dump|dump32|dumpblock|gettap  name hostfile
;      .mdr M1.MDR tap ALL.TAP              all the files to a .TAP
;      .mdr M9.MDR new                      an empty cartridge
;      .mdr M2.MDR label Forth              change the label
;      .mdr M2.MDR erase old                erase a file
;      .mdr M2.MDR rename|copy old new      rename, copy a file
;      .mdr M1.MDR autorun run 10           LOAD starts it at line 10
;      .mdr M1.MDR noautorun run|*          no more
;      .mdr M2.MDR fix                      correct wrong checksums
;      .mdr M2.MDR put|puttext|put32|putblock  name hostfile
;      .mdr M1.MDR puttap ALL.TAP           the files of a .TAP
;
;  .mdr alone prints this list.  The texts are those of the words of
;  lib/MDR.f (itself a port of mdr.pl,
;  https://github.com/mattsteeldue/zxmdr): MDR-CAT, MDR-SECTORS ...
;  Plan in planners/MDR-DOT-PLAN.md.
;
;  .MDR format: 254 sectors of 543 bytes, then the write-protect byte.
;  Each sector:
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
;  Build (from project/dot_MDR):
;      sjasmplus --zxnext --lst=list/mdr.lst source/mdr.asm
;  ______________________________________________________________________
;
;  HOW TO READ THIS LISTING
;
;  Each routine does what a word of lib/MDR.f does, often with the
;  same name (MDR-SCAN -> Scan, MDR-KIND -> Kind...): the Forth is the
;  readable version, and the two must give the same text and write
;  the same bytes.  The dot-command conventions (entry in HL, Fc=1 +
;  A=0 + HL for an error, HL for IX in the hooks, rst $10 to print)
;  are explained at the top of mdv.asm, and come from the official
;  "NextZXOS and esxDOS APIs" (doc/NextZXOS_and_esxDOS_APIs.md); the
;  comments marked [API] repeat it.
;
;  MEMORY.  A dot-command gets 8K, $2000-$3FFF, for code and data.
;  The code takes almost all of it, so the data live in an 8K page of
;  RAM asked of NextZXOS (IDE_BANK, "allocate": the system chooses
;  which) and seen through MMU4, at $8000-$9FFF, for as long as the
;  command runs.  Why MMU4, of the six slots:
;    - MMU2-MMU3 hold the screen and the system variables, which the
;      ROM uses to print;
;    - MMU6-MMU7 ($C000-$FFFF) are where +3DOS pages its own memory
;      while it writes to a file: printing to a stream redirected to a
;      file (OPEN # 2,"o>cat.txt") leaves the default banking there.
;      The core of .vforth met it (project/CLAUDE.md, "ROM calls on
;      Rom_Stack");
;    - MMU4 is where .vforth keeps its own page while it calls the ROM:
;      tested on the real machine.
;  BASIC's stack may be anywhere between STKEND and RAMTOP, so in MMU4
;  as well: the command moves SP into its page (from $A000 down) once
;  the page is mapped, and puts the BASIC one back before leaving.
;  The arguments of the command are in a BASIC line, that may be in
;  MMU4 too: they are copied into the 8K first.
;
;  LEAVING.  Whatever happens -- the end of a command, an error, BREAK
;  pressed at a "scroll?" -- the way out is Leave: MMU4 as it was,
;  SP of BASIC, files closed, page given back.  BREAK is caught with
;  M_ERRH, without which NextZXOS would end the command at once,
;  leaving our page in MMU4 under BASIC.
;
;  The work is done in two passes.
;
;   1. Scan: the file is read once, sector after sector, and each
;      sector is distilled into an entry of 16 bytes of the table Tab:
;      its number, its status (free, used, bad) and its descriptor.
;
;   2. Every question is asked of the table, not of the file ("how
;      many sectors bear this name?", "which is record 0 of this
;      file?"): each question is a loop over the 254 entries.  The
;      file is read again only for the data of a sector, with F_SEEK.
;
;  A Microdrive has no directory: a file is the set of the sectors
;  that bear its name, each telling its record number; record 0 opens
;  the file and, for a file saved with SAVE *"m", starts with the 9
;  bytes of the tape header (type, length, start...).
;
;  Conventions: Fc=0 / Fc=1 for success / failure; Z/NZ to answer a
;  question; the routines that walk the table count with C, so B is
;  free for djnz.
;  ______________________________________________________________________

                DEVICE  ZXSPECTRUMNEXT  ; SAVEBIN needs a device

SECT            equ     543             ; bytes of a sector
NSECT           equ     254             ; sectors of a cartridge

; NextZXOS / esxDOS calls (rst $08)
M_P3DOS         equ     $94
M_ERRH          equ     $95
F_OPEN          equ     $9A
F_CLOSE         equ     $9B
F_READ          equ     $9D
F_WRITE         equ     $9E
F_SEEK          equ     $9F
IDE_BANK        equ     $01BD           ; through M_P3DOS

; F_OPEN modes
M_READ          equ     $01             ; read an existing file
M_RW            equ     $03             ; read and write an existing file
M_NEW           equ     $06             ; write a new file, error if it is
M_NEWHDR        equ     $46             ; the same, with a +3DOS header

CHANS           equ     $5C4F           ; channel table (system variables)
CURCHL          equ     $5C51           ; current channel

DATA            equ     $8000           ; the page, through MMU4
STACK_TOP       equ     $A000           ; SP while the page is there

                org     $2000           ; [API] where a dot always runs

;  ______________________________________________________________________
;
;  entry: HL = the arguments, ended by $0D, ':' or $00 (0 if none)

Start:
                ; SP kept, so that Leave can return from any depth by
                ; putting it back; IX kept, as the hooks and Num use it
                ld      (Saved_SP), sp
                ld      (Saved_IX), ix
                ld      a, h
                or      l
                jp      z, Help

                ; the arguments into the 8K, while they can be read
                ld      de, Argbuf
                ld      b, 127
.copy:
                ld      a, (hl)
                and     a
                jr      z, .copied
                cp      $0D
                jr      z, .copied
                cp      ':'
                jr      z, .copied
                ld      (de), a
                inc     hl
                inc     de
                djnz    .copy
.copied:
                xor     a
                ld      (de), a
                ld      hl, Argbuf
.blank:
                ld      a, (hl)
                inc     hl
                cp      ' '
                jr      z, .blank
                and     a
                jp      z, Help                 ; blanks only
                call    Get_Page

                ; the cartridge, then the command (none: the catalogue)
                ld      de, Fname
                call    Next_Word
                ld      de, Wbuf
                call    Next_Word
                jp      z, Do_Cat
                ld      hl, Wbuf                ; lower case
.lower:
                ld      a, (hl)
                and     a
                jr      z, Lookup
                cp      'A'
                jr      c, .nl
                cp      'Z' + 1
                jr      nc, .nl
                add     a, 32
                ld      (hl), a
.nl:
                inc     hl
                jr      .lower

;  the command in Wbuf, looked for in Cmd_Tab: jump to its routine
;  (each name ends with bit 7 on its last letter, then the address)
Lookup:
                ld      hl, Cmd_Tab
.entry:
                ld      a, (hl)
                and     a
                jr      z, .unknown
                ld      de, Wbuf
.char:
                ld      a, (hl)
                and     $7F
                ld      b, a
                ld      a, (de)
                cp      b
                jr      nz, .skip
                ld      a, (hl)
                inc     hl
                inc     de
                bit     7, a
                jr      z, .char
                ld      a, (de)                 ; the whole name: and
                and     a                       ; the word ends here too?
                jr      nz, .addr
                ld      a, (hl)
                inc     hl
                ld      h, (hl)
                ld      l, a
                jp      (hl)
.skip:
                ld      a, (hl)
                inc     hl
                bit     7, a
                jr      z, .skip
.addr:
                inc     hl
                inc     hl
                jr      .entry
.unknown:
                ld      hl, Err_Cmd
                jp      Fail

;  .mdr alone, or with blanks only: the list of the commands
Help:
                ld      hl, Txt_Help
                call    Type_Z
                ld      ix, (Saved_IX)
                and     a
                ret

;  ______________________________________________________________________
;
;  the 8K page, and the way out
;
;  [API] M_P3DOS ($94) calls a +3DOS / NextZXOS routine: DE = which,
;  C = 7 (the RAM bank it wants, 7 for these), its own entry registers
;  in the alternate set (B'C', D'E', H'L'); it answers in the main
;  set, Fc=1 for success.  IDE_BANK: H = 0 (8K pages of the ZX
;  memory), L = 1 "allocate the next free page" -> E = the page, or
;  L = 3 "free page E".  Asked with BASIC's SP, as the call wants.

Get_Page:
                exx
                ld      hl, $0001               ; ZX memory, allocate
                exx
                ld      de, IDE_BANK
                ld      c, 7
                rst     $08
                db      M_P3DOS
                ld      hl, Err_Mem
                jp      nc, Fail
                ld      a, e
                ld      (Page), a
                ld      a, 1
                ld      (Page_Ok), a

                ; [API] M_ERRH: HL = the routine to enter if BASIC raises
                ; an error during rst $10 / rst $18 (BREAK at "scroll?")
                ld      hl, Errh
                rst     $08
                db      M_ERRH

                ; the page of MMU4 now, read from NextReg $54 through
                ; ports $243B (select) and $253B (value); DI, so that an
                ; interrupt does not select another register meanwhile
                ld      bc, $243B
                ld      a, $54
                di
                out     (c), a
                inc     b
                in      a, (c)
                ei
                ld      (Saved_MMU4), a

                ; our page in MMU4, and the stack in it: from here on
                ; we return through Leave only.  The return address is
                ; on BASIC's stack: take it along
                pop     hl
                ld      a, (Page)
                nextreg $54, a
                ld      a, 1
                ld      (Mapped), a
                ld      sp, STACK_TOP
                push    hl
                ld      hl, Argbuf
                ld      (Argp), hl
                ret

;  BASIC raised an error inside a ROM call: A = its code - 1
;  (SP is not ours to trust: Leave sets it before using it)
Errh:
                ld      hl, Err_Break           ; D BREAK - CONT repeats
                cp      12
                jr      z, .msg
                ld      hl, Err_Rom
.msg:
                ld      (Err_Msg), hl
                xor     a
                ld      (Spun), a               ; no more printing
                jr      Leave

;  the end of a command that went well
Ok_Exit:
                ld      hl, 0
;  give up: error message at HL (bit 7 on its last character)
Fail:
                ld      (Err_Msg), hl
;  MMU4 as it was, BASIC's SP, files closed, page freed; then back to
;  BASIC, with the error at Err_Msg if there is one
Leave:
                ld      a, (Mapped)
                and     a
                jr      z, .unmapped
                ld      a, (Saved_MMU4)
                nextreg $54, a
                xor     a
                ld      (Mapped), a
.unmapped:
                ld      sp, (Saved_SP)
                ld      a, (Spun)
                and     a
                call    nz, Unspin
                call    Close_All
                ld      a, (Page_Ok)
                and     a
                jr      z, .nopage
                xor     a
                ld      (Page_Ok), a
                ld      a, (Page)
                exx
                ld      e, a
                ld      hl, $0003               ; ZX memory, free page E
                exx
                ld      de, IDE_BANK
                ld      c, 7
                rst     $08
                db      M_P3DOS
.nopage:
                ld      ix, (Saved_IX)
                ld      hl, (Err_Msg)
                ld      a, h
                or      l
                ret     z                       ; Fc=0 (or resets it)
                xor     a                       ; A=0, Fc=1: HL is the text
                scf
                ret

;  give up with "<name>text": the 10-byte name at HL, trailing blanks
;  dropped, then the z-string at DE, built in Ebuf
Fail_Name:
                push    de
                ld      de, Ebuf
                ld      bc, 10
                ldir
                ld      b, 10
.trim:
                dec     de
                ld      a, (de)
                cp      ' '
                jr      nz, .kept
                djnz    .trim
                dec     de
.kept:
                inc     de
                pop     hl
.copy:
                ld      a, (hl)
                and     a
                jr      z, .end
                ld      (de), a
                inc     hl
                inc     de
                jr      .copy
.end:
                dec     de
                ld      a, (de)
                or      $80
                ld      (de), a
                ld      hl, Ebuf
                jr      Fail

;  ______________________________________________________________________
;
;  command line

;  the next word of the arguments into a z-string at DE; Z if none
Next_Word:
                ld      hl, (Argp)
                call    Get_Word
                ld      (Argp), hl
                ret

;  the same, but there must be one
Arg_Z:
                call    Next_Word
                ret     nz
Bad_Args:
                ld      hl, Err_Args
                jp      Fail

;  the next word as a cartridge file name at DE: 10 bytes, blank padded
Arg_Name:
                push    de
                ld      h, d
                ld      l, e
                ld      bc, 10
                ld      a, ' '
                call    Fill_Mem
                ld      de, Wbuf
                call    Arg_Z
                pop     de
                ld      a, c                    ; its length, from Get_Word
                cp      11
                jr      c, .n
                ld      a, 10
.n:
                ld      c, a
                ld      b, 0
                ld      hl, Wbuf
                ldir
                ret

;  copy the next blank-delimited word at HL into a z-string at DE,
;  63 bytes at most; HL left past it. Z if there was none, C = length.
Get_Word:
                ld      a, (hl)
                cp      ' '
                jr      nz, .start
                inc     hl
                jr      Get_Word
.start:
                ld      b, 63
                ld      c, 0                    ; bytes copied
.loop:
                ld      a, (hl)
                call    Word_End
                jr      z, .done
                ld      (de), a
                inc     de
                inc     hl
                inc     c
                djnz    .loop
.done:
                xor     a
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

;  ______________________________________________________________________
;
;  files
;
;  [API] the hooks take the address the documentation puts in IX in HL
;  when called from a dot; this code loads both with the same value.
;  Two files may be open: the cartridge (Handle) and a file of the SD
;  card the command reads or writes (Ohandle).  $FF: not open.

;  [API] F_OPEN: A = drive ('*' the default), name in HL (IX), B =
;  mode, DE = an 8-byte header buffer (written into a new file with
;  mode $40).  (C gets a copy of B: the emulator reads it there)
;  open the cartridge with mode B; HL = the message if it fails
Open_Cart:
                push    hl
                ld      hl, Fname
                call    Open_Any
                pop     hl
                jp      c, Fail
                ld      (Handle), a
                ret

;  open the host file with mode B; HL = the message if it fails
Open_Host:
                push    hl
                ld      hl, Host
                call    Open_Any
                pop     hl
                jp      c, Fail
                ld      (Ohandle), a
                ret

Open_Any:
                push    hl
                pop     ix
                ld      a, '*'
                ld      c, b
                ld      de, Hdr8
                rst     $08
                db      F_OPEN
                ret

;  the cartridge for reading, scanned
Open_R:
                ld      b, M_READ
                ld      hl, Err_Open
                call    Open_Cart
                jp      Scan

;  the cartridge for reading and writing, scanned; the head of the
;  next free sector starts at the highest sector number
Open_RW:
                ld      b, M_RW
                ld      hl, Err_Open
                call    Open_Cart
                call    Scan
                ld      a, (Maxh)
                ld      (Headp), a
                ret

;  close both files, if open, errors ignored
Close_All:
                ld      hl, Handle
                call    Close_At
                ld      hl, Ohandle
;  close the file whose handle is at HL, if open; Fc on error
Close_At:
                ld      a, (hl)
                ld      (hl), $FF
                cp      $FF
                ret     z                       ; not open: Fc=0 from cp
                rst     $08
                db      F_CLOSE
                ret

;  close the host file: only now its writes are safe
Close_Host:
                ld      hl, Ohandle
                call    Close_At
                ret     nc
                ld      hl, Err_Close
                jp      Fail

;  close the cartridge, and the command is over
Done:
                ld      hl, Handle
                call    Close_At
                jp      nc, Ok_Exit
                ld      hl, Err_Close
                jp      Fail

;  read BC bytes into HL from the cartridge, or the host file (HR);
;  DE = bytes read.  [API] F_READ returns the count in BC and in DE:
;  fewer than asked is not an error, it is the end of the file
Read:
                ld      a, (Handle)
                jr      Rd
HR:
                ld      a, (Ohandle)
Rd:
                push    hl
                pop     ix
                rst     $08
                db      F_READ
                ret     nc
                ld      hl, Err_Read
                jp      Fail

;  write BC bytes at HL to the cartridge, or the host file (W)
Write_Cart:
                ld      a, (Handle)
                jr      Wr
W:
                ld      a, b
                or      c
                ret     z
                ld      a, (Ohandle)
Wr:
                push    hl
                pop     ix
                rst     $08
                db      F_WRITE
                ret     nc
                ld      hl, Err_Write
                jp      Fail

;  a line feed to the host file
Lf:
                ld      hl, Eol
                ld      bc, 1
                jr      W

;  move to byte E (0..255) of sector A
;
;  The offset is A*543 + E, up to 253*543 + 255 = 137634: more than 16
;  bits.  A*543 = A*512 + A*31, and A*512 is A shifted left by 9: put
;  A in H (*256), then add hl,hl (*2), whose carry is bit 16.
;  [API] F_SEEK: A = handle, BCDE = the offset (32 bits, B the
;  highest byte), L (IXL) = 0 "from the start of the file"
Seek:
                push    de
                ld      l, a
                ld      h, 0
                ld      d, h
                ld      e, l
                ld      b, 5                    ; HL = A * 32
.x32:
                add     hl, hl
                djnz    .x32
                and     a
                sbc     hl, de                  ; A * 31
                ex      de, hl
                ld      h, a
                ld      l, 0
                add     hl, hl                  ; A * 512, carry into bit 16
                ld      bc, 0
                rl      c
                add     hl, de
                jr      nc, .nc1
                inc     c
.nc1:
                pop     de
                ld      d, 0
                add     hl, de
                jr      nc, .nc2
                inc     c
.nc2:
                ex      de, hl                  ; BC:DE = offset
                ld      a, (Handle)
Seek_A:
                ld      hl, 0
                push    hl
                pop     ix                      ; from the start
                rst     $08
                db      F_SEEK
                ret     nc
                ld      hl, Err_Seek
                jp      Fail

;  back to the start of the host file
Rewind:
                ld      bc, 0
                ld      de, 0
                ld      a, (Ohandle)
                jr      Seek_A

;  ______________________________________________________________________
;
;  memory and checksums

;  fill BC bytes at HL with A (none if BC is 0)
;  (the first byte by hand, then ldir copies it along, one place on)
Fill_Mem:
                ld      e, a
                ld      a, b
                or      c
                ret     z
                ld      (hl), e
                dec     bc
                ld      a, b
                or      c
                ret     z
                ld      d, h
                ld      e, l
                inc     de
                ldir
                ret

;  sum of BC bytes at HL, modulo 255, into A
;
;  Modulo 255 with no division: when the sum passes 255 the carry is
;  added back (adc a, 0), as 256 = 1 modulo 255.  The sum stays in
;  0..255, where 255 means 0: made 0 at the end.  (dec bc sets no
;  flag, so BC = 0 is tested by hand; D keeps A meanwhile)
Sum255:
                xor     a
.loop:
                add     a, (hl)
                adc     a, 0
                inc     hl
                dec     bc
                ld      d, a
                ld      a, b
                or      c
                ld      a, d
                jr      nz, .loop
                cp      255
                ret     nz
                xor     a
                ret

;  xor of BC bytes at HL, into A (0 if BC is 0)
Xor:
                ld      d, 0
.loop:
                ld      a, b
                or      c
                ld      a, d
                ret     z
                xor     (hl)
                ld      d, a
                inc     hl
                dec     bc
                jr      .loop

;  the 14 bytes at HL do not match the checksum after them: NZ
;  (the header, bytes 0-13 then HDCHK; the descriptor, 15-28 then
;  DESCHK: both are 14 bytes followed by their checksum)
Chk14:
                ld      bc, 14
                call    Sum255
                cp      (hl)
                ret

;  HL = smaller of HL and DE, unsigned
;  (sbc then add gives HL back, and the carry of the add is the same
;  as the borrow of the sbc: C if HL < DE)
Min:
                and     a
                sbc     hl, de
                add     hl, de
                ret     c
                ex      de, hl
                ret

;  DEHL = HL * 512 (HL < 32768)
;  (L into H is *256; add hl,hl is *2, its carry into E)
Mul512:
                ld      d, 0
                ld      e, h
                ld      h, l
                ld      l, 0
                add     hl, hl
                rl      e
                ret

;  ______________________________________________________________________
;
;  the table, entry i:
;    +0 HDNUMB  +1 status: 0 free, 1 used, 2 bad
;    +2 RECFLG  +3 RECNUM  +4 RECLEN  +6 RECNAM
;
;  +2..+15 are bytes 15..28 of the sector, the descriptor, copied as
;  they are: the offsets inside it stay the same, shifted by 13.
;  Entry i is the i-th sector of the file; HDNUMB, the number written
;  in the sector, is another thing (254 down to 1, in tape order).

;  HL = entry A
;  (16 bytes an entry: four add hl,hl make A*16)
Entry:
                push    de
                ld      l, a
                ld      h, 0
                add     hl, hl
                add     hl, hl
                add     hl, hl
                add     hl, hl
                ld      de, Tab
                add     hl, de
                pop     de
                ret

;  HL = name of entry A
Name:
                call    Entry
                push    de
                ld      de, 6
                add     hl, de
                pop     de
                ret

;  A = status of entry A
Status_Of:
                call    Entry
                inc     hl
                ld      a, (hl)
                ret

;  A = record number of entry A
Recnum_Of:
                call    Entry
                inc     hl
                inc     hl
                inc     hl
                ld      a, (hl)
                ret

;  HL = flags of entry A, the first half of Flg
Flg_Of:
                ld      hl, Flg
                jr      Add_A

;  HL = group byte of entry A
;  (the second half of Flg: 254 group bytes after the 254 flags)
Grp:
                ld      hl, Flg + NSECT
Add_A:
                add     a, l
                ld      l, a
                ret     nc
                inc     h
                ret

;  compare 10 bytes at HL and DE as unsigned: Z equal, C if HL < DE
;  (the order of names in the catalogue: byte by byte, as MDR-CMP)
Cmp10:
                ld      b, 10
.loop:
                ld      a, (de)
                cp      (hl)
                jr      nz, .diff
                inc     hl
                inc     de
                djnz    .loop
                ret                             ; Z, NC
.diff:
                ; A = (de), compared with (hl): C if (de) < (hl)
                ; we want C if (hl) < (de): flip
                ccf
                ret     nc                      ; (de) < (hl): NC NZ
                ; (de) > (hl): here C; make sure NZ is kept
                ret

;  entry C is used and named as the 10 bytes at DE: Z
;  (BC and DE kept)
Is_Named:
                ld      a, c
                call    Status_Of
                dec     a
                ret     nz
                push    bc
                push    de
                ld      a, c
                call    Name
                call    Cmp10
                pop     de
                pop     bc
                ret

;  sector in Buf is bad: Fc. Also sets Dbad.
;  (the test of mdr.pl and MDR-BAD?: number 255, or a wrong data
;  checksum on data whose xor is zero.  Dbad remembers the wrong
;  checksum on its own, for the flags of Keep)
Bad:
                ld      hl, Buf + 30
                ld      bc, 512
                call    Sum255
                ld      hl, Buf + 542
                cp      (hl)
                ld      a, 0                    ; ld, not xor: keep Z
                jr      z, .ok
                dec     a                       ; $FF: wrong
.ok:
                ld      (Dbad), a
                and     a
                jr      z, .num
                ld      hl, Buf + 30            ; xor of the data
                ld      bc, 512
                call    Xor
                and     a
                scf
                ret     z                       ; all-zero xor: bad
.num:
                ld      a, (Buf + 1)
                cp      255
                scf
                ret     z
                and     a
                ret

;  A = status of the sector in Buf: 0 free, 1 used, 2 bad
;  (used: the last record of a file, RECFLG bit 1, or a full one,
;  RECLEN = 512 = $0200, bit 1 of its high byte.  MDR-STATUS)
Sect_Status:
                call    Bad
                ld      a, 2
                ret     c
                ld      a, (Buf + 15)
                ld      b, a
                ld      a, (Buf + 18)
                or      b
                and     2
                ret     z
                ld      a, 1
                ret

;  ______________________________________________________________________
;
;  labels: 8 slots of 10 bytes and a count
;
;  Every sector carries the label of the cartridge (HDNAME).  They
;  should all be the same, but a cartridge formatted twice, or
;  patched, may mix them: the catalogue shows the one met most often
;  (Master) and, if there are several, all of them with their counts.
;  A slot is 12 bytes: the label, then a 16-bit count.

;  HL = label slot A
Lab:
                push    de
                ld      l, a
                ld      h, 0
                add     hl, hl
                add     hl, hl                  ; *4
                ld      d, h
                ld      e, l
                add     hl, hl                  ; *8
                add     hl, de                  ; *12
                ld      de, Labs
                add     hl, de
                pop     de
                ret

;  count once more the label at DE; A = its slot
;  (a label not met yet takes a new slot; past 8 labels, the others
;  are all counted in the last slot)
Slot:
                ld      c, 0
.find:
                ld      a, (Nlab)
                cp      c
                jr      z, .none
                push    bc
                push    de
                ld      a, c
                call    Lab
                call    Cmp10
                pop     de
                pop     bc
                jr      z, .count
                inc     c
                jr      .find
.none:
                cp      8                       ; A = Nlab here
                jr      c, .new
                ld      c, 7                    ; more than 8: the last
                jr      .count
.new:
                ld      a, c
                call    Lab
                ex      de, hl
                push    bc
                ld      bc, 10
                ldir
                pop     bc
                xor     a                       ; the count: 0
                ld      (de), a
                inc     de
                ld      (de), a
                ld      hl, Nlab
                inc     (hl)
.count:
                ld      a, c
                call    Lab
                ld      de, 10
                add     hl, de
                inc     (hl)                    ; a 16-bit inc in memory
                jr      nz, .done
                inc     hl
                inc     (hl)
.done:
                ld      a, c
                ret

;  HL = count of label slot A
Lab_Count:
                call    Lab
                ld      de, 10
                add     hl, de
                ld      a, (hl)
                inc     hl
                ld      h, (hl)
                ld      l, a
                ret

;  ______________________________________________________________________
;
;  reading the cartridge

;  distil the sector in Buf into entry A
;
;  Besides the entry, one flag byte per sector in Flg:
;      bit 1  header checksum wrong
;      bit 2  descriptor checksum wrong
;      bit 3  data checksum wrong
;      bits 4-6  the label slot of the sector (not for a bad one)
;  A wrong header or descriptor on a sector that is not bad counts as
;  a warning (Warn): the totals report them.
;  And Map: for each sector number, the entry last read with it, so
;  that the writing commands find "sector number n" at once.  Map is
;  at the start of the page, $8000: H = $80, L = the number.
Keep:
                ld      (Cur), a
                ld      hl, Buf + 1
                ld      l, (hl)
                ld      h, high Map
                ld      (hl), a
                call    Entry
                ld      a, (Buf + 1)
                ld      (hl), a
                ld      b, a
                ld      a, (Maxh)
                cp      b
                jr      nc, .max
                ld      a, b
                ld      (Maxh), a
.max:
                push    hl
                inc     hl
                inc     hl
                ex      de, hl
                ld      hl, Buf + 15
                ld      bc, 14
                ldir
                call    Sect_Status
                pop     hl
                inc     hl
                ld      (hl), a
                ld      (St), a
                ; flags: 2 header, 4 descriptor, 8 data checksum wrong
                ld      hl, Buf
                call    Chk14
                ld      e, 0
                jr      z, .h
                ld      e, 2
.h:
                push    de
                ld      hl, Buf + 15
                call    Chk14
                pop     de
                jr      z, .d
                set     2, e
.d:
                ld      a, (Dbad)
                and     a
                jr      z, .b
                set     3, e
.b:
                ld      a, (St)
                cp      2
                jr      z, .store
                ld      a, e
                and     6
                jr      z, .slot
                ld      hl, (Warn)
                inc     hl
                ld      (Warn), hl
.slot:
                push    de
                ld      de, Buf + 4
                call    Slot
                pop     de
                add     a, a                    ; slot * 16: bits 4-6
                add     a, a
                add     a, a
                add     a, a
                or      e
                ld      e, a
.store:
                ld      a, (Cur)
                call    Flg_Of
                ld      (hl), e
                ret

;  read the whole cartridge into the table
;
;  Sector by sector, 543 bytes each, until 254 or a short read (an
;  image may be truncated: N says how many sectors there are).  Then
;  the byte after the last sector, the write-protect flag.  Then the
;  label of the cartridge (Master) and the files (Mark).
Scan:
                xor     a
                ld      (N), a
                ld      (Nlab), a
                ld      (Maxh), a
                ld      (Wp), a
                ld      hl, 0
                ld      (Warn), hl
                ld      hl, Flg                 ; flags and groups
                ld      bc, 2 * NSECT
                call    Fill_Mem                ; A = 0
                ld      hl, Map                 ; no sector numbered yet
                ld      bc, 256
                ld      a, 255
                call    Fill_Mem
.loop:
                ld      a, (N)
                call    Spin
                ld      hl, Buf
                ld      bc, SECT
                call    Read
                ; DE >= SECT?  DE - SECT, as DE + (-SECT): the carry
                ; comes out set exactly when DE >= SECT
                ld      hl, -SECT
                add     hl, de
                jr      nc, .end                ; a short read
                ld      a, (N)
                call    Keep
                ld      hl, N
                inc     (hl)
                ld      a, (hl)
                cp      NSECT
                jr      c, .loop
                ; the byte after the last sector
                ld      hl, Buf
                ld      bc, 1
                call    Read
                ld      a, d
                or      e
                jr      z, .end
                ld      a, (Buf)
                ld      (Wp), a
.end:
                call    Unspin
                call    Master
                jp      Mark                    ; jp: Mark's ret is ours

;  progress mark for sector A, as SHOW-PROGRESS: one of ")+-/" then a
;  backspace, so the text starts where the mark was
;  (A and 6 is 0, 2, 4 or 6, changing every second sector; ')' + that
;  is ')', '+', '-', '/': a turning bar, more or less)
Spin:
                and     6
                add     a, ')'
                push    af
                ld      a, 1
                ld      (Spun), a
                pop     af
                jr      Mark_On_Screen

;  wipe the last mark, as MDR-UNSPIN
Unspin:
                xor     a
                ld      (Spun), a
                ld      a, ' '
;  print A and a backspace on the screen, whatever the current stream;
;  as SHOW-PROGRESS does with 2 SELECT ... DEVICE @ SELECT, the channel
;  in use is put back afterwards. Channel S is taken straight from the
;  table, not through stream 2, which may be redirected to a file
;  (OPEN # 2,"o>cat.txt" before .mdr)
;
;  How: CHANS points to the channel table of BASIC, where each channel
;  is 5 bytes (output routine, input routine, letter) and the first
;  two are K and S.  The ROM routine CHAN-FLAG ($1615) makes the
;  channel at HL the current one (CURCHL) and sets its flags.
;  [API] rst $18, dw address: call a routine of the 48K ROM from a dot
Mark_On_Screen:
                push    hl
                push    de
                push    bc
                ld      hl, (CURCHL)
                ld      (Saved_Ch), hl
                push    af
                ld      hl, (CHANS)
                ld      de, 5                   ; K, then S: 5 bytes each
                add     hl, de
                rst     $18
                dw      $1615                   ; CHAN-FLAG: channel S
                pop     af
                call    Emit
                ld      a, 8                    ; backspace
                call    Emit
                ld      hl, (Saved_Ch)
                rst     $18
                dw      $1615                   ; CHAN-FLAG: back to HL
                pop     bc
                pop     de
                pop     hl
                ret

;  the label met most often, the first in name order on a tie
;  (Ml starts at slot 0; each other slot i wins with a higher count,
;  or with the same count and a name sorting before.  The result is
;  copied to Mlab, blanks if no label was met at all)
Master:
                xor     a
                ld      (Ml), a
                ld      c, 1
.loop:
                ld      a, (Nlab)
                cp      c
                jr      z, .copy
                jr      c, .copy
                push    bc
                ld      a, c
                call    Lab_Count
                push    hl
                ld      a, (Ml)
                call    Lab_Count
                ex      de, hl                  ; DE = count of Ml
                pop     hl                      ; HL = count of i
                and     a
                sbc     hl, de
                pop     bc
                jr      c, .next                ; fewer
                jr      nz, .take               ; more
                push    bc
                ld      a, c
                call    Lab
                push    hl
                ld      a, (Ml)
                call    Lab
                ex      de, hl
                pop     hl
                call    Cmp10                   ; lab i < lab Ml ?
                pop     bc
                jr      nc, .next
.take:
                ld      a, c
                ld      (Ml), a
.next:
                inc     c
                jr      .loop
.copy:
                ld      hl, Mlab
                ld      bc, 10
                ld      a, ' '
                call    Fill_Mem
                ld      a, (Nlab)
                and     a
                ret     z
                ld      a, (Ml)
                call    Lab
                ld      de, Mlab
                ld      bc, 10
                ldir
                ret

;  ______________________________________________________________________
;
;  the questions asked of the table
;
;  Ii is "the file at hand": these routines compare other entries with
;  entry Ii.  Same is the building block; the others are loops of it.

;  entry C has status A and the name of entry Ii: Z
Same:
                ld      b, a
                ld      a, c
                call    Status_Of
                cp      b
                ret     nz
                push    bc
                ld      a, c
                call    Name
                push    hl
                ld      a, (Ii)
                call    Name
                pop     de
                call    Cmp10
                pop     bc
                ret

;  no entry before Ii has status St and the name of Ii: Z
;  (so that each file is listed once, by its first entry)
First:
                ld      c, 0
.loop:
                ld      a, (Ii)
                cp      c
                ret     z
                ld      a, (St)
                call    Same
                jr      z, .no
                inc     c
                jr      .loop
.no:
                or      1                       ; NZ
                ret

;  some used entry with the name of Ii holds record 0: Z
Rec0:
                ld      c, 0
.loop:
                ld      a, (N)
                cp      c
                jr      z, .no
                ld      a, 1
                call    Same
                jr      nz, .next
                ld      a, c
                call    Recnum_Of
                and     a
                ret     z
.next:
                inc     c
                jr      .loop
.no:
                or      1
                ret

;  HL = how many entries have status St and the name of Ii
Cnt:
                ld      hl, 0
                ld      c, 0
.loop:
                ld      a, (N)
                cp      c
                ret     z
                push    hl
                ld      a, (St)
                call    Same
                pop     hl
                jr      nz, .next
                inc     hl
.next:
                inc     c
                jr      .loop

;  DEHL = bytes held by the used entries with the name of Ii
;  (the sum of RECLEN: the true size of the data, whatever the header
;  says; the catalogue shows it as "Actual")
Size:
                ld      hl, 0
                ld      (Acc), hl
                ld      (Acc + 2), hl
                ld      c, 0
.loop:
                ld      a, (N)
                cp      c
                jr      z, .done
                ld      a, 1
                call    Same
                jr      nz, .next
                call    Acc_Len
.next:
                inc     c
                jr      .loop
.done:
                ld      hl, (Acc)
                ld      de, (Acc + 2)
                ret

;  Acc += RECLEN of entry C
;  (Acc is 32 bits: the carry of the low half goes into the high one)
Acc_Len:
                ld      a, c
                call    Entry
                ld      de, 4
                add     hl, de
                ld      e, (hl)
                inc     hl
                ld      d, (hl)
                ld      hl, (Acc)
                add     hl, de
                ld      (Acc), hl
                ret     nc
                ld      hl, (Acc + 2)
                inc     hl
                ld      (Acc + 2), hl
                ret

;  choose the entry that stands for each file: record 0, or the first
;  entry of a file that has lost it (group 1, or 2 if 0 bytes long);
;  and the first entry of each erased file (group 4)
;
;  The groups are bits, so that List can ask for several at once with
;  a mask (Sel): the catalogue lists group 1, sectors 1 and then 6.
;  An erased file is one whose sectors were freed: their descriptors
;  still bear the name.
Mark:
                xor     a
.loop:
                ld      (Ii), a
                ld      hl, N
                cp      (hl)
                ret     z
                call    Status_Of
                cp      1
                jr      nz, .free
                inc     hl
                inc     hl
                ld      a, (hl)                 ; RECNUM
                and     a
                jr      z, .file
                ld      a, 1
                ld      (St), a
                call    First
                jr      nz, .next
                call    Rec0
                jr      z, .next
.file:
                call    Size
                ld      a, h
                or      l
                or      d
                or      e
                ld      b, 1
                jr      nz, .set
                inc     b
                jr      .set
.free:
                and     a
                jr      nz, .next
                ld      (St), a
                call    First
                jr      nz, .next
                ld      b, 4
.set:
                ld      a, (Ii)
                call    Grp
                ld      (hl), b
.next:
                ld      a, (Ii)
                inc     a
                jr      .loop

;  call the routine at HL for each entry, A = the entry, with the
;  progress mark (the loops of the writing commands)
For_Each:
                ld      (Fcall), hl
                xor     a
.loop:
                ld      (Fi), a
                ld      hl, N
                cp      (hl)
                ret     z
                call    Spin
                ld      a, (Fi)
                ld      hl, (Fcall)
                call    Call_HL
                ld      a, (Fi)
                inc     a
                jr      .loop

Call_HL:
                jp      (hl)

;  ______________________________________________________________________
;
;  printing

;  [API] rst $10: print A on the current stream through the 48K ROM.
;  The registers are kept for the callers; IX too, which Num uses as
;  its digit pointer
Emit:
                push    hl
                push    de
                push    bc
                push    ix
                rst     $10
                pop     ix
                pop     bc
                pop     de
                pop     hl
                ret

Cr:
                ld      a, $0D
                jr      Emit

Space:
                ld      a, ' '
                jr      Emit

;  B spaces
Spaces:
                call    Space
                djnz    Spaces
                ret

;  type the z-string at HL
Type_Z:
                ld      a, (hl)
                and     a
                ret     z
                call    Emit
                inc     hl
                jr      Type_Z

;  the 10 bytes of a name at HL, a control code as a space
;  (codes from $90 lose bit 7, and if what is left is a control code
;  they are not printed at all: what EMIT of vForth does, so that the
;  Forth and the dot print the same names)
Type_Name:
                ld      b, 10
.loop:
                ld      a, (hl)
                cp      $90
                jr      c, .lo
                and     $7F
                cp      ' '
                jr      c, .skip                ; as EMIT: not printed
.lo:
                cp      ' '
                jr      nc, .out
                ld      a, ' '
.out:
                call    Emit
.skip:
                inc     hl
                djnz    .loop
                ret

;  CR, the name of entry Want and a space: the start of a warning
;  (after wiping the progress mark, as the Forth does)
Warn_Name:
                call    Unspin
                call    Cr
                ld      hl, Want
                call    Type_Name
                jp      Space

;  DEHL to decimal: the digits stored backwards before Digits_End,
;  IX = the first, B = how many
;
;  Division by 10 of a 32-bit number, one bit at a time (long
;  division, as on paper but in base 2): shift DEHL left into A; when
;  A reaches 10, take 10 off and set the quotient bit, which goes
;  into bit 0 of L, just freed by the shift.  After 32 bits DEHL is
;  the quotient and A the remainder: the last digit.  The digits come
;  last first, so they are stored backwards from Digits_End (IX).
Digits_Of:
                ld      ix, Digits_End
                ld      b, 0                    ; digits
.div:
                push    bc
                ld      b, 32
                xor     a
.bit:
                add     hl, hl
                rl      e
                rl      d
                rla
                cp      10
                jr      c, .z
                sub     10
                inc     l
.z:
                djnz    .bit
                pop     bc
                add     a, '0'
                dec     ix
                ld      (ix+0), a
                inc     b
                ld      a, h
                or      l
                or      d
                or      e
                jr      nz, .div
                ret

;  DEHL as decimal, right aligned in C columns, padded with A
Num:
                ld      (Pad), a
                push    bc
                call    Digits_Of
                pop     de                      ; E = width
                ld      a, e
                sub     b
                jr      c, .digits
                jr      z, .digits
.pad:
                push    af
                ld      a, (Pad)
                call    Emit
                pop     af
                dec     a
                jr      nz, .pad
.digits:
                ld      a, (ix+0)
                call    Emit
                inc     ix
                djnz    .digits
                ret

;  HL as decimal in C columns, blank padded
Num16:
                ld      de, 0
;  DEHL as decimal in C columns, blank padded
Num32:
                ld      a, ' '
                jr      Num

;  A as three digits, zero padded
Num3:
                ld      l, a
                ld      h, 0
                ld      de, 0
                ld      c, 3
                ld      a, '0'
                jr      Num

;  A as two hex digits, B kept (MDR-H.: vForth's digits are upper case)
Hex2:
                push    af
                rrca
                rrca
                rrca
                rrca
                call    .nib
                pop     af
.nib:
                and     15
                add     a, '0'
                cp      '9' + 1
                jr      c, .out
                add     a, 7
.out:
                jp      Emit

;  the kind A, 0-5, as 4 letters
;  (one string, "ProgNumbCharCodeScrnPrnt": kind A starts at A*4)
Type_Kind:
                add     a, a
                add     a, a
                ld      hl, Txt_Kinds
                call    Add_A
                ld      b, 4
.loop:
                ld      a, (hl)
                call    Emit
                inc     hl
                djnz    .loop
                ret

;  ______________________________________________________________________
;
;  the catalogue and its kin

;  the label, the write protection, every label when there are several
;  (the labels in name order: Ranked gives the slot of rank 0, 1, ...)
Header:
                ld      hl, Txt_Header
                call    Type_Z
                ld      hl, Mlab
                call    Type_Name
                ld      a, (Wp)
                and     a
                jr      z, .labels
                ld      hl, Txt_Wprot
                call    Type_Z
.labels:
                ld      a, (Nlab)
                cp      2
                jr      c, .end
                xor     a
.loop:
                ld      (Rk), a
                call    Ranked
                ld      (Cur), a
                call    Cr
                ld      b, 8
                call    Spaces
                ld      a, (Cur)
                call    Lab
                call    Type_Name
                ld      hl, Txt_Open
                call    Type_Z
                ld      a, (Cur)
                call    Lab_Count
                ld      c, 0
                call    Num16
                ld      hl, Txt_Times
                call    Type_Z
                ld      a, (Rk)
                inc     a
                ld      hl, Nlab
                cp      (hl)
                jr      c, .loop
.end:
                jp      Cr

;  A = the rank of label slot A in name order
;  (how many labels sort before it: sorting with no sorting, as
;  there are 8 labels at most)
Rank:
                ld      (Cur2), a
                ld      c, 0                    ; slot j
                ld      b, 0                    ; rank
.loop:
                ld      a, (Nlab)
                cp      c
                ld      a, b
                ret     z
                push    bc
                ld      a, c
                call    Lab
                push    hl
                ld      a, (Cur2)
                call    Lab
                pop     de
                call    Cmp10                   ; lab i vs lab j
                pop     bc
                jr      z, .next
                jr      c, .next
                inc     b                       ; lab i > lab j
.next:
                inc     c
                jr      .loop

;  A = the label slot whose rank is Rk (0 if none)
Ranked:
                ld      c, 0
.loop:
                ld      a, (Nlab)
                cp      c
                jr      z, .none
                push    bc
                ld      a, c
                call    Rank
                pop     bc
                ld      hl, Rk
                cp      (hl)
                ld      a, c
                ret     z
                inc     c
                jr      .loop
.none:
                xor     a
                ret

;  the name of entry C sorts after the one listed last (Prev): NZ
After_Cmp:
                ld      a, c
                call    Name
                push    hl
                ld      a, (Prev)
                call    Name
                pop     de
                call    Cmp10                   ; prev < this: C
                ld      a, 0
                rla                             ; A = 1 if after
                and     a                       ; NZ if after
                ret

;  A = next entry to list in name order, 255 when none is left;
;  the files are those whose group is in Sel
;
;  The files are listed in name order without being sorted: each time,
;  the smallest name that is still bigger than the last one listed
;  (Prev).  n files cost n passes over the table, and no memory.
Next:
                ld      a, 255
                ld      (Best), a
                ld      c, 0
.loop:
                ld      a, (N)
                cp      c
                jr      z, .done
                ld      a, c
                call    Grp
                ld      a, (Sel)
                and     (hl)
                jr      z, .next
                ld      a, (Prev)
                inc     a
                jr      z, .after               ; none listed yet
                push    bc
                call    After_Cmp
                pop     bc
                jr      z, .next
.after:
                ld      a, (Best)
                inc     a
                jr      z, .take
                push    bc
                ld      a, c
                call    Name
                push    hl
                ld      a, (Best)
                call    Name
                ex      de, hl
                pop     hl
                call    Cmp10                   ; this < best: C
                pop     bc
                jr      nc, .next
.take:
                ld      a, c
                ld      (Best), a
.next:
                inc     c
                jr      .loop
.done:
                ld      a, (Best)
                ret

;  list in name order the files of the groups in A, calling for each
;  the routine at HL with A = its entry (MDR-LIST and its xt)
List:
                ld      (Sel), a
                ld      (Lcall), hl
                ld      a, 255
                ld      (Prev), a
.loop:
                call    Next
                cp      255
                ret     z
                push    af
                ld      hl, (Lcall)
                call    Call_HL
                pop     af
                ld      (Prev), a
                jr      .loop

;  read the 9 bytes that open record 0 of entry A into Buf
;
;  The header SAVE *"m" puts at the start of the data, as on tape:
;      0     type: 0 program, 1 number array, 2 char array, 3 bytes
;      1-2   length
;      3-4   start address (for a program, where it was in memory)
;      5-6   program: its length without the variables, that is
;            where they start; array: its name
;      7-8   program: the autostart line, >= 32768 if none
;  The table does not hold it: the file is read again, at byte 30
;  (DATA) of that sector.
Detail:
                ld      e, 30
                call    Seek
                ld      hl, Buf
                ld      bc, 9
                jp      Read

;  K = kind of the file whose record 0 is entry Ii, detail in Buf
;
;  As MDR-KIND: a PRINT file (RECFLG bit 2 reset) with data is Prnt,
;  it has no header; otherwise the header type says it, and bytes of
;  6912 at 16384 are a screen, Scrn.  A type past 3 is Prnt too.
;  (C is preset to 5, Prnt, and changed only when the header says so)
Kind:
                ld      a, (Ii)
                call    Entry
                inc     hl
                inc     hl
                ld      b, (hl)                 ; RECFLG
                inc     hl
                inc     hl
                ld      a, (hl)
                inc     hl
                or      (hl)                    ; RECLEN
                ld      c, 5
                jr      z, .header
                bit     2, b
                jr      z, .set
.header:
                ld      a, (Buf)
                cp      4
                jr      nc, .set
                ld      c, a
                cp      3
                jr      nz, .set
                ld      hl, (Buf + 1)
                ld      de, 6912
                and     a
                sbc     hl, de
                jr      nz, .set
                ld      hl, (Buf + 3)
                ld      de, 16384
                sbc     hl, de                  ; carry is 0: Z above
                jr      nz, .set
                inc     c
.set:
                ld      a, c
                ld      (K), a
                ret

;  the sector numbers of the file Ii with status St, from the highest:
;  eight at most
;  (each turn, Maxb finds the highest number below the last one
;  printed: the numbers come out in order without sorting them)
Sects:
                ld      hl, 256
                ld      (Last), hl
                xor     a
.loop:
                ld      (Kk), a
                call    Maxb
                jr      c, .end
                ld      a, (Kk)
                cp      8
                jr      z, .more
                and     a
                jr      z, .first
                ld      a, ','
                call    Emit
.first:
                ld      a, l
                ld      (Last), hl
                call    Num3
                ld      a, (Kk)
                inc     a
                jr      .loop
.more:
                ld      hl, Txt_More
                jp      Type_Z
.end:
                ret

;  HL = the highest sector number below Last among the entries with
;  status St and the name of Ii; Fc if none
;  (Best16 = -1 means none yet: bit 7 of its high byte)
Maxb:
                ld      hl, -1
                ld      (Best16), hl
                ld      c, 0
.loop:
                ld      a, (N)
                cp      c
                jr      z, .done
                ld      a, (St)
                call    Same
                jr      nz, .next
                ld      a, c
                call    Entry
                ld      e, (hl)
                ld      d, 0                    ; DE = HDNUMB
                ld      hl, (Last)
                and     a
                sbc     hl, de                  ; DE < Last ?
                jr      z, .next
                jr      c, .next
                ld      hl, (Best16)
                bit     7, h
                jr      nz, .take
                and     a
                sbc     hl, de                  ; DE > best ?
                jr      nc, .next
.take:
                ld      (Best16), de
.next:
                inc     c
                jr      .loop
.done:
                ld      hl, (Best16)
                bit     7, h
                scf
                ret     nz
                and     a
                ret

;  a file that has lost its record 0: type Bad!, 512 bytes a sector
;  (without record 0 there is no header: the length shown is the
;  sectors found times 512, the most they can hold)
Lost:
                ld      hl, Txt_Bad
                call    Type_Z
                ld      a, 1
                ld      (St), a
                call    Cnt
                call    Mul512
                ld      c, 8
                call    Num32
                jr      Space_Name

;  type, length and name of the file whose record 0 is entry Ii
;  (the length from the header, or the actual size for a Prnt file,
;  which has no header)
File:
                ld      a, (Ii)
                call    Detail
                call    Kind
                call    Size
                ld      (Sz), hl
                ld      (Sz + 2), de
                ld      a, (K)
                call    Type_Kind
                ld      a, (K)
                cp      5
                jr      z, .sz
                ld      hl, (Buf + 1)
                ld      de, 0
                jr      .len
.sz:
                ld      hl, (Sz)
                ld      de, (Sz + 2)
.len:
                ld      c, 8
                call    Num32
;  a space and the name of entry Ii
Space_Name:
                call    Space
                ld      a, (Ii)
                call    Name
                jp      Type_Name

;  entry A (Ii) has lost its record 0: NZ
Is_Lost:
                ld      (Ii), a
                call    Recnum_Of
                and     a
                ret

;  one line of the catalogue: the file that entry A stands for
;
;  The columns of Txt_Titles: Type, Bytes and Filename always; then by
;  kind: Addr. and Actual (the true size); for a program also Vars and
;  Line; for an array its name, A() or A$(); for Prnt nothing more.
;  A file without record 0 shows its sector numbers instead.
Line:
                push    af
                call    Cr
                pop     af
                call    Is_Lost
                jr      z, .file
                call    Lost
                jr      Sects_1
.file:
                call    File
                ld      a, (K)
                cp      5
                ret     z
                ld      hl, (Buf + 3)
                ld      c, 7
                call    Num16
                ld      hl, (Sz)
                ld      de, (Sz + 2)
                ld      c, 7
                call    Num32
                ld      a, (K)
                and     a
                jr      nz, .num
                ld      hl, (Buf + 5)
                ld      c, 7
                call    Num16
                ld      hl, (Buf + 7)
                bit     7, h                    ; no autostart line
                ret     nz
                ld      c, 7
                jp      Num16
.num:
                cp      1
                jr      nz, .chr
                ld      b, 4
                call    Spaces
                ld      a, (Buf + 5)            ; the array letter, as
                add     a, 64                   ; the header keeps it
                and     $7F
                call    Emit
                ld      hl, Txt_Paren
                jp      Type_Z
.chr:
                cp      2
                ret     nz
                ld      b, 3
                call    Spaces
                ld      a, (Buf + 5)
                and     $7F
                call    Emit
                ld      hl, Txt_Dollar
                jp      Type_Z

;  a space, then the sectors of the used file Ii
Sects_1:
                call    Space
                ld      a, 1
                ld      (St), a
                jp      Sects

;  one line of "sectors": the file and its sectors (MDR-SLINE)
Sline:
                push    af
                call    Cr
                pop     af
                call    Is_Lost
                jr      z, .file
                call    Lost
                jr      Sects_1
.file:
                call    File
                jr      Sects_1

;  one line of the erased files: a group of free sectors with the same
;  name, marked by "-", or a used file of 0 bytes (MDR-FLINE)
Fline:
                ld      (Ii), a
                call    Grp
                ld      a, (hl)
                and     4
                ld      a, 0
                jr      nz, .st
                inc     a
.st:
                ld      (St), a
                call    Cr
                ld      hl, Txt_Freew
                call    Type_Z
                call    Cnt
                call    Mul512
                ; Er += DEHL, DEHL kept
                push    hl
                push    de
                ld      bc, (Er)
                add     hl, bc
                ld      (Er), hl
                ex      de, hl
                ld      bc, (Er + 2)
                adc     hl, bc
                ld      (Er + 2), hl
                pop     de
                pop     hl
                ld      c, 8
                call    Num32
                call    Space_Name
                ld      a, (St)
                and     a
                ld      a, '-'
                jr      z, .m
                ld      a, ' '
.m:
                call    Emit
                ld      hl, Txt_Sect
                call    Type_Z
                jp      Sects

;  the bad sectors, one a line; the highest is the tape junction
;  (a bad sector numbered as the highest number met, Maxh: mdr.pl
;  calls it the tape junction, the place where the endless loop of
;  tape is joined)
Bads:
                ld      c, 0
.loop:
                ld      a, (N)
                cp      c
                ret     z
                ld      a, c
                call    Status_Of
                cp      2
                jr      nz, .next
                push    bc
                call    Cr
                ld      hl, Txt_Bad_
                call    Type_Z
                ld      hl, 512
                ld      c, 8
                call    Num16
                ld      b, 13
                call    Spaces
                pop     bc
                push    bc
                ld      a, c
                call    Entry
                ld      a, (hl)
                push    af
                ld      l, a
                ld      h, 0
                ld      c, 0
                call    Num16
                pop     af
                ld      hl, Maxh
                cp      (hl)
                jr      nz, .nj
                ld      hl, Txt_Junction
                call    Type_Z
.nj:
                pop     bc
.next:
                inc     c
                jr      .loop

;  DEHL = 512 * the entries whose status is A
Count:
                ld      b, a
                ld      c, 0
                ld      hl, 0
.loop:
                ld      a, (N)
                cp      c
                jp      z, Mul512
                push    hl
                ld      a, c
                call    Status_Of
                pop     hl
                cp      b
                jr      nz, .next
                inc     hl
.next:
                inc     c
                jr      .loop

;  CR, DEHL in 12 columns, the text at BC, then DEHL as K in 4
;  (K = (bytes + 512) / 1024, rounded: dividing by 1024 is moving the
;  bytes one place down, /256, then two shifts right, /4)
Total:
                push    bc
                push    hl
                push    de
                call    Cr
                ld      c, 12
                call    Num32
                pop     de
                pop     hl
                pop     bc
                push    hl
                push    de
                ld      h, b
                ld      l, c
                call    Type_Z
                pop     de
                pop     hl
                ld      bc, 512                 ; round to K
                add     hl, bc
                jr      nc, .nc
                inc     de
.nc:
                ld      l, h                    ; / 256
                ld      h, e
                ld      e, d
                ld      d, 0
                srl     e                       ; / 4
                rr      h
                rr      l
                srl     e
                rr      h
                rr      l
                ld      c, 4                    ; 12+13+4+2 = 31 columns:
                call    Num32                   ; fits LAYER 0 (<= 127 K)
                ld      hl, Txt_K
                jp      Type_Z

;  the totals; with A not 0, also the bytes of the erased files (Er)
;  (used: the bytes of data, the sum of RECLEN; bad and free: 512 a
;  sector; then the warnings, if any)
Totals:
                ld      (Tf), a
                ld      hl, 0
                ld      (Acc), hl
                ld      (Acc + 2), hl
                ld      c, 0
.loop:
                ld      a, (N)
                cp      c
                jr      z, .used
                ld      a, c
                call    Status_Of
                cp      1
                call    z, Acc_Len
                inc     c
                jr      .loop
.used:
                ld      hl, (Acc)
                ld      de, (Acc + 2)
                ld      bc, Txt_Used
                call    Total
                ld      a, (Tf)
                and     a
                jr      z, .bad
                ld      hl, (Er)
                ld      de, (Er + 2)
                ld      bc, Txt_Erased
                call    Total
.bad:
                ld      a, 2
                call    Count
                ld      bc, Txt_Badt
                call    Total
                xor     a
                call    Count
                ld      bc, Txt_Free
                call    Total
                ld      hl, (Warn)
                ld      a, h
                or      l
                ret     z
                call    Cr
                ld      c, 0
                call    Num16
                ld      hl, Txt_Warn
                jp      Type_Z

;  one line of "info": sector, record, flags, length, name, what it
;  is; a wrong checksum: hd! header, de! descriptor, da! data; the
;  label, when it is not the one in the Header line (MDR-ILINE)
Iline:
                ld      (Cur), a
                call    Cr
                ld      a, (Cur)
                call    Entry
                ld      (Ent), hl
                ld      a, (hl)
                call    Num3                    ; sector number
                call    Space
                ld      a, (Cur)
                call    Recnum_Of
                call    Num3
                call    Space
                ld      hl, (Ent)
                inc     hl
                inc     hl
                ld      a, (hl)
                call    Hex2                    ; RECFLG
                call    Space
                ld      hl, (Ent)
                ld      de, 5
                add     hl, de
                ld      a, (hl)
                call    Hex2                    ; RECLEN, high byte
                dec     hl
                ld      a, (hl)
                call    Hex2                    ; and low
                call    Space
                ld      hl, (Ent)
                ld      de, 6
                add     hl, de
                call    Type_Name
                ld      hl, (Ent)
                inc     hl
                ld      a, (hl)                 ; status
                inc     hl
                ld      b, (hl)                 ; RECFLG
                cp      2
                jr      nz, .notbad
                ld      hl, Txt_Badw
                jp      Type_Z
.notbad:
                and     a
                jr      z, .free
                bit     2, b
                ld      hl, Txt_Prn
                call    z, Type_Z
                bit     1, b
                ld      hl, Txt_Eof
                call    nz, Type_Z
                ld      c, 14
                jr      .mask
.free:
                ld      hl, Txt_Freel
                call    Type_Z
                ld      c, 6                    ; data of a free sector
.mask:
                ld      a, (Cur)
                call    Flg_Of
                ld      a, (hl)
                ld      (Fmask), a
                and     c
                ld      b, a
                bit     1, b
                ld      hl, Txt_Hd
                call    nz, Type_Z
                bit     2, b
                ld      hl, Txt_De
                call    nz, Type_Z
                bit     3, b
                ld      hl, Txt_Da
                call    nz, Type_Z
                ld      a, (Fmask)
                rrca
                rrca
                rrca
                rrca
                and     7
                ld      hl, Ml
                cp      (hl)
                ret     z
                push    af
                call    Space
                pop     af
                call    Lab
                jp      Type_Name

;  .mdr cart [cat]
Do_Cat:
                call    Open_R
                call    Header
                call    Cr
                ld      hl, Txt_Titles
                call    Type_Z
                ld      a, 1                    ; group: the files
                ld      hl, Line
                call    List
                call    Cr
                call    Bads
                xor     a
End_Totals:
                call    Totals
End_Cr:
                call    Cr
                jp      Ok_Exit

;  .mdr cart sectors: the sectors of each file, then the erased files
Do_Sectors:
                call    Open_R
                call    Header
                call    Cr
                ld      hl, Txt_Stitles
                call    Type_Z
                ld      a, 1
                ld      hl, Sline
                call    List
                call    Cr
                ld      hl, 0
                ld      (Er), hl
                ld      (Er + 2), hl
                ld      a, 6                    ; erased, and of 0 bytes
                ld      hl, Fline
                call    List
                call    Cr
                call    Bads
                ld      a, 1
                jr      End_Totals

;  .mdr cart info: every sector, in the order of the file
Do_Info:
                call    Open_R
                call    Header
                call    Cr
                ld      hl, Txt_Ititles
                call    Type_Z
                xor     a
.loop:
                ld      (Fi), a
                ld      hl, N
                cp      (hl)
                jr      z, End_Cr
                call    Iline
                ld      a, (Fi)
                inc     a
                jr      .loop

;  ______________________________________________________________________
;
;  extracting: get, dump, dump32, dumpblock, gettap, tap
;
;  Mode says what is written: 0 get, 1 dump, 2 dump32, 3 dumpblock,
;  4 tap.  The host file must not exist yet (mode $06: "new").

;  record 0 of the file Want: A = its entry; error if there is none
Find:
                ld      c, 0
.loop:
                ld      a, (N)
                cp      c
                jr      z, .miss
                ld      de, Want
                call    Is_Named
                jr      nz, .next
                ld      a, c
                call    Recnum_Of
                and     a
                ld      a, c
                ret     z
.next:
                inc     c
                jr      .loop
.miss:
                ld      hl, Want
Not_Found:
                ld      de, Txt_Notfound
                jp      Fail_Name

;  the sector holding record A of the file Want: A = its entry; Fc if
;  none
Rec:
                ld      (Rr), a
                ld      c, 0
.loop:
                ld      a, (N)
                cp      c
                scf
                ret     z
                ld      de, Want
                call    Is_Named
                jr      nz, .next
                ld      a, c
                call    Recnum_Of
                ld      hl, Rr
                cp      (hl)
                ld      a, c
                ret     z                       ; Fc=0 from cp
.next:
                inc     c
                jr      .loop

;  the type, length and two parameters of a file, in the +3DOS order
;  that is also the one of a tape header, from the detail of record 0
;  in Buf, into Hdr8 (MDR-PARAMS)
Params:
                ld      hl, Hdr8
                ld      bc, 8
                xor     a
                call    Fill_Mem
                ld      a, (K)
                cp      5
                ret     nc
                ld      a, (Buf)
                ld      (Hdr8), a
                ld      hl, (Buf + 1)
                ld      (Hdr8 + 1), hl
                ld      a, (Buf)
                and     a
                jr      nz, .arr
                ld      hl, (Buf + 7)           ; autostart line
                ld      de, (Buf + 5)           ; vars offset
                jr      .set
.arr:
                cp      3
                jr      z, .code
                ld      hl, (Buf + 5)           ; variable name
                ld      de, (Buf + 7)
                jr      .set
.code:
                ld      hl, (Buf + 3)           ; start address
                ld      de, 32768
.set:
                ld      (Hdr8 + 3), hl
                ld      (Hdr8 + 5), de
                ret

;  what Body needs of the file whose record 0 is entry A (MDR-PREP)
Prep:
                ld      (Ii), a
                call    Detail
                call    Kind
                ld      hl, (Buf + 1)
                ld      (Left), hl
                jr      Params

;  write BC bytes at HL as the mode wants them (MDR-OUT)
Out:
                ld      a, (Mode)
                cp      4
                jr      nz, .nx
                push    hl
                push    bc
                call    Xor_Tx
                pop     bc
                pop     hl
.nx:
                ld      a, (Mode)
                sub     2
                cp      2
                jr      c, Rows_W               ; dump32, dumpblock
                jp      W

;  Tx ^= the xor of BC bytes at HL (BC > 0): the tape checksum
Xor_Tx:
                call    Xor
                ld      hl, Tx
                xor     (hl)
                ld      (hl), a
                ret

;  cut BC bytes at HL in lines of 32 (MDR-ROWS-W)
Rows_W:
                ld      (Pa), hl
                ld      (Pn), bc
.loop:
                ld      hl, (Pn)
                ld      a, h
                or      l
                ret     z
                ld      hl, 32
                ld      de, (Rn)
                and     a
                sbc     hl, de
                ld      de, (Pn)
                call    Min
                ld      b, h
                ld      c, l
                push    bc
                ld      hl, (Rn)
                ld      de, Row
                add     hl, de
                ex      de, hl
                ld      hl, (Pa)
                ldir
                ld      (Pa), hl
                pop     bc
                ld      hl, (Rn)
                add     hl, bc
                ld      (Rn), hl
                ld      hl, (Pn)
                and     a
                sbc     hl, bc
                ld      (Pn), hl
                ld      a, (Rn)
                cp      32
                call    z, Row_Out
                jr      .loop

;  write the line in Row, after a "\ Screen# n" header every 16
;  (MDR-ROW-OUT; trailing blanks as mdr.pl's A32 means them: NUL,
;  space, TAB, LF, VT, FF, CR)
Row_Out:
                ld      a, (Mode)
                cp      3
                jr      nz, .row
                ld      a, (Rows)
                and     15
                jr      nz, .row
                call    Lf
                call    Lf
                ld      hl, Txt_Scr
                ld      bc, 10
                call    W
                ld      hl, (Rows)
                ld      b, 4
.div16:
                srl     h
                rr      l
                djnz    .div16
                inc     hl
                ld      de, 0
                call    Digits_Of
                push    ix
                pop     hl
                ld      c, b
                ld      b, 0
                call    W
                call    Lf
.row:
                ld      bc, (Rn)
.trim:
                ld      a, b
                or      c
                jr      z, .out
                ld      hl, Row - 1
                add     hl, bc
                ld      a, (hl)
                and     a
                jr      z, .cut
                cp      ' '
                jr      z, .cut
                sub     9
                cp      5
                jr      nc, .out
.cut:
                dec     bc
                jr      .trim
.out:
                ld      hl, Row
                call    W
                call    Lf
                ld      hl, 0
                ld      (Rn), hl
                ld      hl, (Rows)
                inc     hl
                ld      (Rows), hl
                ret

;  append record Rr, held in entry A, to the host file (MDR-XFER)
Xfer:
                ld      (Cur), a
                ld      a, (Rr)
                call    Spin
                ld      a, (Cur)
                ld      e, 30
                call    Seek
                ld      hl, Buf
                ld      bc, 513
                call    Read
                ld      hl, Buf
                ld      bc, 512
                call    Sum255
                ld      hl, Buf + 512
                cp      (hl)
                jr      z, .ok
                call    Unspin
                call    Cr
                ld      hl, Txt_Record
                call    Type_Z
                ld      a, (Rr)
                ld      l, a
                ld      h, 0
                ld      c, 0
                call    Num16
                call    Space
                ld      hl, Txt_Chk
                call    Type_Z
.ok:
                ; the 9 bytes of the header are not data
                ld      a, (Cur)
                call    Entry
                ld      de, 4
                add     hl, de
                ld      e, (hl)
                inc     hl
                ld      d, (hl)                 ; DE = RECLEN
                ld      hl, Buf
                ld      a, (K)
                cp      5
                jr      nc, .len                ; Prnt: no header
                ld      a, (Rr)
                and     a
                jr      nz, .left
                ld      hl, Buf + 9
                ex      de, hl
                ld      bc, 9
                and     a
                sbc     hl, bc
                jr      nc, .n
                ld      hl, 0
.n:
                ex      de, hl
.left:
                ; no more than the header says: the rest of the last
                ; sector is not part of the file
                push    hl
                ld      hl, (Left)
                call    Min
                ex      de, hl                  ; DE = what is written
                ld      hl, (Left)
                and     a
                sbc     hl, de
                ld      (Left), hl
                pop     hl
.len:
                ld      b, d
                ld      c, e
                jp      Out

;  the tape header block of the file named as entry A, and the head of
;  its data block (MDR-TAPHDR)
Taphdr:
                push    af
                ld      hl, Ln
                ld      bc, 21
                xor     a
                call    Fill_Mem
                ld      a, 19
                ld      (Ln), a
                ld      a, (Hdr8)
                ld      (Ln + 3), a
                pop     af
                call    Name
                ld      de, Ln + 4
                ld      bc, 10
                ldir
                ld      hl, Hdr8 + 1
                ld      bc, 6
                ldir
                ld      hl, Ln + 2
                ld      bc, 18
                call    Xor
                ld      (Ln + 20), a
                ld      hl, Ln
                ld      bc, 21
                call    W
                ld      hl, (Left)
                inc     hl
                inc     hl
                ld      (Ln), hl
                ld      a, 255
                ld      (Ln + 2), a
                ld      (Tx), a
                ld      hl, Ln
                ld      bc, 3
                jp      W

;  the file Want, whose record 0 is entry A, to the open host file
;  (MDR-BODY)
Body:
                ld      b, a
                ld      a, (Mode)
                cp      4
                jr      nz, .recs
                ld      a, (K)
                cp      5
                ld      a, b
                call    c, Taphdr
.recs:
                xor     a
.loop:
                ld      (Rr2), a
                call    Rec
                jr      c, .end
                ld      b, a
                ld      a, (Rr2)
                ld      (Rr), a
                ld      a, b
                call    Xfer
                ld      a, (Rr2)
                inc     a
                jr      .loop
.end:
                ld      a, (Rn)
                and     a
                call    nz, Row_Out
                ld      a, (Mode)
                cp      4
                ret     nz
                ld      a, (K)
                cp      5
                ret     nc
                ld      hl, (Left)
                ld      a, h
                or      l
                jr      z, .tx
                call    Warn_Name
                ld      hl, Txt_Chk
                call    Type_Z
.tx:
                ld      hl, Tx
                ld      bc, 1
                jp      W

;  the counts of Row_Out and Rows_W
Init_Rows:
                ld      hl, 0
                ld      (Rn), hl
                ld      (Rows), hl
                ret

;  .mdr cart get|dump|dump32|dumpblock|gettap name hostfile
Do_Get:
                xor     a
                jr      Extract
Do_Dump:
                ld      a, 1
                jr      Extract
Do_Dump32:
                ld      a, 2
                jr      Extract
Do_Dumpblock:
                ld      a, 3
                jr      Extract
Do_Gettap:
                ld      a, 4
Extract:
                ld      (Mode), a
                ld      de, Want
                call    Arg_Name
                ld      de, Host
                call    Arg_Z
                call    Init_Rows
                call    Open_R
                call    Find
                push    af
                call    Prep
                ; with a +3DOS header unless it is a PRINT file or the
                ; bytes only are wanted (MDR-CREATE)
                ld      b, M_NEW
                ld      a, (K)
                cp      5
                jr      nc, .create
                ld      a, (Mode)
                and     a
                jr      nz, .create
                ld      b, M_NEWHDR
.create:
                ld      hl, Err_Create
                call    Open_Host
                pop     af
                call    Body
End_Host:
                call    Close_Host
                jp      Ok_Exit

;  a file of List to the open .TAP; a PRINT file has no place on tape
;  (MDR-TAP1)
Tap1:
                call    Is_Lost
                ret     nz
                ld      a, (Ii)
                call    Name
                ld      de, Want
                ld      bc, 10
                ldir
                ld      a, (Ii)
                push    af
                call    Prep
                pop     bc
                ld      a, (K)
                cp      5
                ret     nc
                ld      a, b
                jp      Body

;  .mdr cart tap tapfile: all the files to a new .TAP, in name order
Do_Tap:
                ld      a, 4
                ld      (Mode), a
                ld      de, Host
                call    Arg_Z
                call    Init_Rows
                call    Open_R
                ld      b, M_NEW
                ld      hl, Err_Create
                call    Open_Host
                ld      a, 1
                ld      hl, Tap1
                call    List
                jr      End_Host

;  ______________________________________________________________________
;
;  changing the cartridge
;
;  The cartridge is opened for reading and writing and changed in
;  place, sector by sector, as mdr.pl does: keep a copy.  Only the
;  sectors that change are written.

;  the file named as the 10 bytes at DE holds some byte, as mdr.pl
;  means it: NZ (MDR-HAVE?)
Have:
                ld      c, 0
.loop:
                ld      a, (N)
                cp      c
                ret     z
                call    Is_Named
                jr      z, .found
                inc     c
                jr      .loop
.found:
                ld      a, c
                ld      (Ii), a
                call    Size
                ld      a, h
                or      l
                or      d
                or      e
                ret

;  the file named at DE must exist
Must:
                push    de
                call    Have
                pop     hl
                ret     nz
                jp      Not_Found

;  the name at DE must be free
Unused:
                push    de
                call    Have
                pop     hl
                ret     z
                ld      de, Txt_Exists
                jp      Fail_Name

;  the descriptor in Buf, from entry A, with its checksum
Setdesc:
                call    Entry
                inc     hl
                inc     hl
                ld      de, Buf + 15
                ld      bc, 14
                ldir
                ld      hl, Buf + 15
                ld      bc, 14
                call    Sum255
                ld      (Buf + 29), a
                ret

;  descriptor and checksum of entry A into Buf, then descriptor, data
;  and checksum in Buf to its sector (MDR-SETDESC MDR-SEC)
Setdesc_Sec:
                push    af
                call    Setdesc
                pop     af
;  descriptor, data and checksum in Buf to sector A
Sec:
                ld      e, 15
                call    Seek
                ld      hl, Buf + 15
                ld      bc, 528
                jp      Write_Cart

;  the entry of sector number A, if it is free: Fc, A = the entry
Free_Q:
                ld      l, a
                ld      h, high Map
                ld      a, (hl)
                cp      255
                jr      z, .no
                ld      e, a
                call    Status_Of
                and     a
                jr      nz, .no
                ld      a, e
                scf
                ret
.no:
                and     a
                ret

;  HL = how many free sectors can be reached (MDR-FREES)
Frees:
                ld      hl, 0
                ld      a, (Maxh)
                and     a
                ret     z
                ld      c, a
.loop:
                push    hl
                push    bc
                ld      a, c
                call    Free_Q
                pop     bc
                pop     hl
                jr      nc, .next
                inc     hl
.next:
                dec     c
                jr      nz, .loop
                ret

;  A = the entry of the next free sector, 255 if none: down from the
;  head, and the head goes two sectors further, for the motor latency,
;  as the Interface 1 does (MDR-FFREE)
Ffree:
                ld      a, (Maxh)
                inc     a
                ld      b, a
                ld      a, (Headp)
                ld      c, a
.loop:
                push    bc
                ld      a, c
                call    Free_Q
                pop     bc
                jr      c, .got
                dec     c
                jr      nz, .next
                ld      a, (Maxh)
                ld      c, a
.next:
                djnz    .loop
                ld      a, 255
                ret
.got:
                ld      e, a
                ld      a, c
                sub     2
                jr      z, .wrap
                jr      nc, .set
.wrap:
                ld      hl, Maxh
                add     a, (hl)
.set:
                ld      (Headp), a
                ld      a, e
                ret

;  the error of a cartridge with no room
Full:
                ld      hl, Err_Full
                jp      Fail

;  free sector A, keeping its name and record number (MDR-WIPE)
Wipe:
                ld      (Cur), a
                call    Entry
                inc     hl
                xor     a
                ld      (hl), a                 ; status
                inc     hl
                ld      (hl), a                 ; RECFLG
                inc     hl
                inc     hl
                ld      (hl), a                 ; RECLEN
                inc     hl
                ld      (hl), a
                ld      hl, Buf + 30
                ld      bc, 513
                call    Fill_Mem
                ld      a, (Cur)
                jp      Setdesc_Sec

;  .mdr cart erase name
Do_Erase:
                call    Arg_Want_RW
                call    Must
                ld      hl, Erase1
For_Done:
                call    For_Each
                jp      Done
Erase1:
                ld      c, a
                ld      de, Want
                call    Is_Named
                ret     nz
                ld      a, c
                jr      Wipe

;  the name Want, then the cartridge for reading and writing; DE = Want
Arg_Want_RW:
                ld      de, Want
                call    Arg_Name
Arg_RW:
                call    Open_RW
                ld      de, Want
                ret

;  .mdr cart rename name newname
Do_Rename:
                call    Arg_Want_To
                ld      hl, Rename1
                jr      For_Done
Rename1:
                ld      c, a
                ld      de, Want
                call    Is_Named
                ret     nz
                ld      a, c
                ld      (Cur), a
                call    Name
                ex      de, hl
                ld      hl, To
                ld      bc, 10
                ldir
                ld      a, (Cur)
                call    Setdesc
                ld      a, (Cur)
                ld      e, 15
                call    Seek
                ld      hl, Buf + 15
                ld      bc, 15
                jp      Write_Cart

;  the names Want and To, the cartridge for reading and writing; Want
;  must be there, To not
Arg_Want_To:
                ld      de, Want
                call    Arg_Name
                ld      de, To
                call    Arg_Name
                call    Arg_RW
                call    Must
                ld      de, To
                jp      Unused

;  .mdr cart copy name newname: copy a file on the cartridge
Do_Copy:
                call    Arg_Want_To
                ; how many sectors the file has, and its highest record
                ; number (MDR-SPAN)
                ld      hl, 0
                xor     a
                ld      (Rmax), a
                ld      c, a
.span:
                ld      a, (N)
                cp      c
                jr      z, .spanned
                push    hl
                ld      de, Want
                call    Is_Named
                pop     hl
                jr      nz, .snext
                inc     hl
                push    hl
                ld      a, c
                call    Recnum_Of
                ld      hl, Rmax
                cp      (hl)
                jr      c, .lower
                ld      (hl), a
.lower:
                pop     hl
.snext:
                inc     c
                jr      .span
.spanned:
                push    hl
                call    Frees
                pop     de
                and     a
                sbc     hl, de
                jp      c, Full
                xor     a
.rec:
                ld      (Rr), a
                call    Spin
                call    Dupr
                ld      a, (Rr)
                ld      hl, Rmax
                cp      (hl)
                jp      z, Done
                inc     a
                jr      .rec

;  copy the sectors holding record Rr (MDR-DUPR)
Dupr:
                ld      c, 0
.loop:
                ld      a, (N)
                cp      c
                ret     z
                ld      de, Want
                call    Is_Named
                jr      nz, .next
                ld      a, c
                call    Recnum_Of
                ld      hl, Rr
                cp      (hl)
                jr      nz, .next
                push    bc
                ld      a, c
                call    Dup1
                pop     bc
.next:
                inc     c
                jr      .loop

;  copy sector A of the file to a free one, under the new name
;  (MDR-DUP1)
Dup1:
                ld      (Cur), a
                ld      e, 15
                call    Seek
                ld      hl, Buf + 15
                ld      bc, 528
                call    Read
                call    Ffree
                ld      (Cur2), a
                call    Entry
                inc     hl
                ld      (hl), 1                 ; used
                inc     hl
                push    hl
                ld      a, (Cur)
                call    Entry
                inc     hl
                inc     hl
                pop     de
                ld      bc, 14
                ldir
                ld      a, (Cur2)
                call    Name
                ex      de, hl
                ld      hl, To
                ld      bc, 10
                ldir
                ld      a, (Cur2)
                jp      Setdesc_Sec

;  .mdr cart label label: change the label, repeated in each sector
Do_Label:
                call    Arg_Want_RW
                ld      hl, Label1
                jp      For_Done
Label1:
                ld      (Cur), a
                ld      e, 0
                call    Seek
                ld      hl, Buf
                ld      bc, 15
                call    Read
                ld      hl, Want
                ld      de, Buf + 4
                ld      bc, 10
                ldir
                ld      hl, Buf
                ld      bc, 14
                call    Sum255
                ld      (Buf + 14), a
                ld      a, (Cur)
                ld      e, 0
                call    Seek
                ld      hl, Buf
                ld      bc, 15
                jp      Write_Cart

;  .mdr cart new: an empty cartridge, which must not exist yet
Do_New:
                ld      b, M_NEW
                ld      hl, Err_Create_C
                call    Open_Cart
                xor     a
.loop:
                ld      (Fi), a
                call    Spin
                ld      hl, Buf
                ld      bc, SECT + 1
                xor     a
                call    Fill_Mem
                ld      hl, Buf + 4
                ld      bc, 10
                ld      a, ' '
                call    Fill_Mem
                ld      a, 1
                ld      (Buf), a                ; HDFLAG
                ld      a, (Fi)
                cpl
                sub     1                       ; 254 - i
                ld      (Buf + 1), a
                ld      hl, Buf
                ld      bc, 14
                call    Sum255
                ld      (Buf + 14), a
                ld      hl, Buf
                ld      bc, SECT
                call    Write_Cart
                ld      a, (Fi)
                inc     a
                cp      NSECT
                jr      c, .loop
                ld      hl, Buf + SECT          ; write-protect: no
                ld      bc, 1
                call    Write_Cart
                jp      Done

;  record 0 of entry A into Buf (MDR-READ0)
Read0:
                ld      (Ii), a
                ld      e, 30
                call    Seek
                ld      hl, Buf
                ld      bc, 512
                call    Read
                jp      Kind

;  write back record 0 of the program at entry Ii, with the autorun
;  line HL (MDR-PATCH)
Patch:
                ld      (Buf + 7), hl
                ld      hl, Buf
                ld      bc, 512
                call    Sum255
                ld      (Buf + 512), a
                ld      a, (Ii)
                ld      e, 30
                call    Seek
                ld      hl, Buf
                ld      bc, 513
                jp      Write_Cart

;  the file Want, which must be a program: record 0 in Buf
;  (MDR-FIND MDR-PROG)
Find_Prog:
                call    Find
                call    Read0
                ld      a, (K)
                and     a
                ret     z
                ld      hl, Err_Prog
                jp      Fail

;  .mdr cart autorun name line: LOAD starts the program at line
Do_Autorun:
                ld      de, Want
                call    Arg_Name
                ld      de, Wbuf
                call    Arg_Z
                ; the number, in decimal
                ld      hl, 0
                ld      de, Wbuf
.digit:
                ld      a, (de)
                and     a
                jr      z, .number
                sub     '0'
                cp      10
                jp      nc, Bad_Args
                push    de
                add     hl, hl                  ; HL * 10 + digit
                ld      d, h
                ld      e, l
                add     hl, hl
                add     hl, hl
                add     hl, de
                ld      e, a
                ld      d, 0
                add     hl, de
                pop     de
                inc     de
                jr      .digit
.number:
                push    hl
                call    Arg_RW
                call    Find_Prog
                pop     hl
                call    Patch
                jp      Done

;  no autorun for the program at entry A, if it is a program with one
;  (MDR-UNAUTO)
Unauto:
                call    Read0
                ld      a, (K)
                and     a
                ret     nz
                ld      hl, (Buf + 7)
                bit     7, h
                ret     nz
                ld      hl, -1
                jp      Patch

;  .mdr cart noautorun name|*: no more autorun; * for all the programs
Do_Noautorun:
                call    Arg_Want_RW
                ld      hl, (Want)
                ld      de, ' ' * 256 + '*'
                and     a
                sbc     hl, de
                jr      z, .all
                call    Find_Prog
                ld      a, (Ii)
                call    Unauto
                jp      Done
.all:
                ld      hl, Noauto1
                jp      For_Done
Noauto1:
                ld      (Cur), a
                call    Grp
                bit     0, (hl)
                ret     z
                ld      a, (Cur)
                call    Is_Lost
                ret     nz
                ld      a, (Cur)
                jr      Unauto

;  .mdr cart fix: correct the wrong checksums, tell how many sectors
;  changed (MDR-FIX)
Do_Fix:
                call    Arg_RW
                ld      hl, 0
                ld      (Fixed), hl
                ld      hl, Fix1
                call    For_Each
                call    Unspin
                call    Cr
                ld      hl, (Fixed)
                ld      c, 0
                call    Num16
                ld      hl, Txt_Fixed
                call    Type_Z
                jp      Done

;  correct the checksums of sector A, the data one if the sector is
;  bad (MDR-FIX1)
Fix1:
                ld      (Cur), a
                call    Flg_Of
                ld      b, (hl)
                ld      a, (Cur)
                call    Status_Of
                cp      2
                ld      a, 14
                jr      z, .m
                ld      a, 6
.m:
                and     b
                ret     z
                ld      (Fmask), a
                ld      a, (Cur)
                ld      e, 0
                call    Seek
                ld      hl, Buf
                ld      bc, SECT
                call    Read
                ld      a, (Fmask)
                bit     1, a
                jr      z, .d
                ld      hl, Buf
                ld      bc, 14
                call    Sum255
                ld      (Buf + 14), a
.d:
                ld      a, (Fmask)
                bit     2, a
                jr      z, .x
                ld      hl, Buf + 15
                ld      bc, 14
                call    Sum255
                ld      (Buf + 29), a
.x:
                ld      a, (Fmask)
                bit     3, a
                jr      z, .w
                ld      hl, Buf + 30
                ld      bc, 512
                call    Sum255
                ld      (Buf + 542), a
.w:
                ld      a, (Cur)
                ld      e, 0
                call    Seek
                ld      hl, Buf
                ld      bc, SECT
                call    Write_Cart
                ld      hl, (Fixed)
                inc     hl
                ld      (Fixed), hl
                ret

;  ______________________________________________________________________
;
;  putting: put, puttext, put32, putblock, puttap
;
;  Mode says how the host file is read: 0 raw, 1 text, 2 put32,
;  3 putblock.  Each sector is filled in Buf and written when the next
;  byte comes, since until then it might be the last one.  The whole
;  host file is read twice (Two_Pass): first only counting the sectors
;  (Dry), then, if they are there, writing them.

;  the sector being filled is done; A = 2 if it ends the file
;  (MDR-FLUSH)
Flush:
                ld      (Ff), a
                ld      hl, (Secs)
                inc     hl
                ld      (Secs), hl
                ld      a, l
                call    Spin
                ld      a, (Dry)
                and     a
                jr      z, .wet
                ld      hl, 0
                ld      (Fill), hl
                ret
.wet:
                call    Ffree
                ld      (Cur), a
                call    Entry
                inc     hl
                ld      (hl), 1                 ; used
                inc     hl
                ld      a, (Ff)
                ld      b, a
                ld      a, (Rf)
                or      b
                ld      (hl), a                 ; RECFLG
                inc     hl
                ld      a, (Recn)
                ld      (hl), a                 ; RECNUM
                inc     hl
                ld      de, (Fill)
                ld      (hl), e                 ; RECLEN
                inc     hl
                ld      (hl), d
                inc     hl
                ex      de, hl
                ld      hl, Want
                ld      bc, 10
                ldir
                ; the rest of the data 0, and its checksum
                ld      hl, 512
                ld      de, (Fill)
                and     a
                sbc     hl, de
                ld      b, h
                ld      c, l
                ld      hl, Buf + 30
                add     hl, de
                xor     a
                call    Fill_Mem
                ld      hl, Buf + 30
                ld      bc, 512
                call    Sum255
                ld      (Buf + 542), a
                ld      a, (Cur)
                call    Setdesc_Sec
                ld      hl, Recn
                inc     (hl)
                ld      hl, 0
                ld      (Fill), hl
                ret

;  put BC bytes at HL in the file being written (MDR-PUTS)
Puts:
                ld      (Pa), hl
                ld      (Pn), bc
.loop:
                ld      hl, (Pn)
                ld      a, h
                or      l
                ret     z
                ld      hl, (Fill)
                ld      de, -512
                add     hl, de
                ld      a, 0
                call    c, Flush                ; Fill = 512: flush it
                ld      hl, 512
                ld      de, (Fill)
                and     a
                sbc     hl, de
                ld      de, (Pn)
                call    Min
                ld      b, h
                ld      c, l
                push    bc
                ld      hl, (Fill)
                ld      de, Buf + 30
                add     hl, de
                ex      de, hl
                ld      hl, (Pa)
                ldir
                ld      (Pa), hl
                pop     bc
                ld      hl, (Fill)
                add     hl, bc
                ld      (Fill), hl
                ld      hl, (Pn)
                and     a
                sbc     hl, bc
                ld      (Pn), hl
                jr      .loop

;  put the byte A
Put1:
                ld      (Cbyte), a
                ld      hl, Cbyte
                ld      bc, 1
                jr      Puts

;  BC blanks
Blanks:
                ld      a, b
                or      c
                ret     z
                push    bc
                ld      a, ' '
                call    Put1
                pop     bc
                dec     bc
                jr      Blanks

;  the file being written ends here (MDR-EOF)
Eof:
                ld      hl, (Fill)
                ld      a, h
                or      l
                ret     z
                ld      a, 2
                jp      Flush

;  a line, blank padded to 32 bytes (MDR-PAD32)
Pad32:
                push    bc
                call    Puts
                pop     bc
                ld      hl, 32
                and     a
                sbc     hl, bc
                ret     c
                ld      b, h
                ld      c, l
                jr      Blanks

;  BC bytes at HL of a text: LF becomes CR, and CR+LF becomes CR
;  (MDR-TEXT)
Text:
                ld      (Ta), hl
                ld      (Tn), bc
.loop:
                ld      hl, (Tn)
                ld      a, h
                or      l
                ret     z
                dec     hl
                ld      (Tn), hl
                ld      hl, (Ta)
                ld      a, (hl)
                inc     hl
                ld      (Ta), hl
                cp      10
                jr      nz, .c
                ld      a, (Wascr)
                and     a
                ld      a, 13
                call    z, Put1
                xor     a
                jr      .s
.c:
                push    af
                call    Put1
                pop     af
                sub     13
                ld      a, 0
                jr      nz, .s
                inc     a
.s:
                ld      (Wascr), a
                jr      .loop

;  BC bytes at HL, a byte at a time, cut in lines (MDR-CHS)
Chs:
                ld      (Ta), hl
                ld      (Tn), bc
.loop:
                ld      hl, (Tn)
                ld      a, h
                or      l
                ret     z
                dec     hl
                ld      (Tn), hl
                ld      hl, (Ta)
                ld      a, (hl)
                inc     hl
                ld      (Ta), hl
                call    Ch
                jr      .loop

;  a byte of a line; past 256 bytes they are lost (MDR-CH)
Ch:
                cp      10
                jr      z, Eoln
                ld      c, a
                ld      hl, (Rn)
                ld      a, h
                and     a
                ret     nz
                ld      de, Ln
                add     hl, de
                ld      (hl), c
                ld      hl, (Rn)
                inc     hl
                ld      (Rn), hl
                ret

;  the line in Ln is complete: a CR before the LF does not count, and
;  empty lines wait for a line that is not, or they end the file
;  unwritten (MDR-EOLN)
Eoln:
                ld      bc, (Rn)
                ld      a, b
                or      c
                jr      z, .empty
                ld      hl, Ln - 1
                add     hl, bc
                ld      a, (hl)
                cp      13
                jr      nz, .line
                dec     bc
                ld      a, b
                or      c
                jr      z, .empty
.line:
                push    bc
.pend:
                ld      hl, (Pend)
                ld      a, h
                or      l
                jr      z, .last
                dec     hl
                ld      (Pend), hl
                ld      hl, Ln
                ld      bc, 0
                call    Row_In
                jr      .pend
.last:
                pop     bc
                ld      hl, Ln
                call    Row_In
                jr      .zero
.empty:
                ld      hl, (Pend)
                inc     hl
                ld      (Pend), hl
.zero:
                ld      hl, 0
                ld      (Rn), hl
                ret

;  a line of put32 or putblock (MDR-ROW-IN)
Row_In:
                ld      a, (Mode)
                cp      3
                jp      nz, Pad32
;  a line of putblock: a header, or one of the 16 of a screen
;  (MDR-BROW)
Brow:
                push    hl
                push    bc
                call    Scr_Q
                pop     bc
                pop     hl
                jr      nz, .row
                ld      de, 10
                add     hl, de
                ld      a, c
                sub     10
                ld      c, a
                jr      nc, .n
                dec     b
.n:
                call    Snum
                jr      Screen
.row:
                ld      a, (Rows)
                cp      16
                ret     nc
                call    Pad32
                ld      hl, (Rows)
                inc     hl
                ld      (Rows), hl
                ret

;  the line of BC bytes at HL is a "\ Screen# n" header: Z (MDR-SCR?)
Scr_Q:
                ld      a, b
                and     a
                jr      nz, .long
                ld      a, c
                cp      11
                jr      c, .no
.long:
                push    hl
                ld      de, 10
                add     hl, de
                ld      a, (hl)
                pop     hl
                sub     '0'
                cp      10
                jr      nc, .no
                ld      de, Txt_Scr
                ld      b, 10
.cmp:
                ld      a, (de)
                cp      (hl)
                ret     nz
                inc     hl
                inc     de
                djnz    .cmp
                ret
.no:
                or      1
                ret

;  HL = the number at HL, in BC bytes (MDR-SNUM)
Snum:
                ex      de, hl
                ld      hl, 0
.loop:
                ld      a, b
                or      c
                ret     z
                ld      a, (de)
                sub     '0'
                cp      10
                ret     nc
                push    bc
                add     hl, hl
                ld      b, h
                ld      c, l
                add     hl, hl
                add     hl, hl
                add     hl, bc
                ld      c, a
                ld      b, 0
                add     hl, bc
                pop     bc
                inc     de
                dec     bc
                jr      .loop

;  putblock: complete the screen being written, blank the screens
;  that were skipped, and start screen HL (MDR-SCREEN)
Screen:
                push    hl
                ld      a, (Rows)
                ld      b, a
                ld      a, 16
                sub     b
                jr      c, .skip
                jr      z, .skip
                ld      l, a
                ld      h, 0
                add     hl, hl                  ; * 32
                add     hl, hl
                add     hl, hl
                add     hl, hl
                add     hl, hl
                ld      b, h
                ld      c, l
                call    Blanks
.skip:
                pop     de
.loop:
                ld      hl, (Scrn)
                and     a
                sbc     hl, de
                jr      nc, .start
                push    de
                ld      bc, 512
                call    Blanks
                pop     de
                ld      hl, (Scrn)
                inc     hl
                ld      (Scrn), hl
                jr      .loop
.start:
                ld      hl, 0
                ld      (Rows), hl
                ld      hl, (Scrn)
                inc     hl
                ld      (Scrn), hl
                ret

;  the whole host file through the filter of Mode (MDR-FEED)
Feed:
                ld      hl, 0
                ld      (Fill), hl
                ld      (Secs), hl
                ld      (Rn), hl
                ld      (Pend), hl
                xor     a
                ld      (Recn), a
                ld      (Wascr), a
                ld      hl, 16
                ld      (Rows), hl
                ld      hl, 1
                ld      (Scrn), hl
.loop:
                ld      hl, In
                ld      bc, 512
                call    HR
                ld      a, d
                or      e
                jr      z, .end
                ld      b, d
                ld      c, e
                ld      hl, In
                ld      a, (Mode)
                and     a
                jr      nz, .m1
                call    Puts
                jr      .loop
.m1:
                dec     a
                jr      nz, .m2
                call    Text
                jr      .loop
.m2:
                call    Chs
                jr      .loop
.end:
                ld      hl, (Rn)
                ld      a, h
                or      l
                call    nz, Eoln
                jp      Eof

;  run the routine at HL on the host file twice: first counting the
;  sectors, then, if they are there, writing them (MDR-2PASS)
Two_Pass:
                ld      (Pcall), hl
                ld      b, M_READ
                ld      hl, Err_Open_F
                call    Open_Host
                ld      a, 1
                ld      (Dry), a
                ld      hl, (Pcall)
                call    Call_HL
                call    Frees
                ld      de, (Secs)
                and     a
                sbc     hl, de
                jp      c, Full
                call    Rewind
                xor     a
                ld      (Dry), a
                ld      hl, (Pcall)
                call    Call_HL
                call    Close_Host
                jp      Done

;  .mdr cart put|puttext|put32|putblock name hostfile: a host file
;  becomes a PRINT file
Do_Put:
                xor     a
                jr      Putfile
Do_Puttext:
                ld      a, 1
                jr      Putfile
Do_Put32:
                ld      a, 2
                jr      Putfile
Do_Putblock:
                ld      a, 3
Putfile:
                ld      (Mode), a
                xor     a
                ld      (Rf), a                 ; RECFLG bit 2 reset
                ld      de, Want
                call    Arg_Name
                ld      de, Host
                call    Arg_Z
                call    Arg_RW
                call    Unused
                ld      hl, Feed
                jr      Two_Pass

;  .mdr cart puttap tapfile: the files of a .TAP; a name already there
;  is skipped with a warning (MDR-PUTTAP)
Do_Puttap:
                ld      a, 4
                ld      (Rf), a                 ; RECFLG bit 2 set
                ld      de, Host
                call    Arg_Z
                call    Arg_RW
                ld      hl, Tape
                jr      Two_Pass

;  warn if A is not the running xor of the .TAP block (MDR-TCHK)
Tchk:
                ld      hl, Tx
                cp      (hl)
                ret     z
                ld      a, (Dry)
                and     a
                ret     nz
                call    Warn_Name
                ld      hl, Txt_Chk
                jp      Type_Z

;  the header block of a .TAP, flag read: the name and the 9 bytes that
;  will open record 0, in Row; a type other than 0-3 is ignored
;  (MDR-THEAD)
Thead:
                ld      hl, Ln
                ld      bc, 18
                call    HR
                ld      hl, Ln + 1
                ld      de, Want
                ld      bc, 10
                ldir
                ld      hl, Ln
                ld      bc, 17
                call    Xor
                ld      (Tx), a
                ld      a, (Ln + 17)
                call    Tchk
                ld      a, (Ln)
                ld      (Row), a
                ld      hl, (Ln + 11)
                ld      (Row + 1), hl
                ld      bc, (Ln + 13)           ; the two parameters
                ld      de, (Ln + 15)
                and     a
                jr      nz, .array
                ld      hl, 23813               ; the PROG of a 48K
                ld      (Row + 3), hl
                ld      (Row + 5), de           ; vars offset
                ld      (Row + 7), bc           ; autostart line
                jr      .has
.array:
                cp      3
                jr      z, .code
                jr      nc, .has
                ld      hl, -1
                ld      (Row + 3), hl
                ld      (Row + 5), bc
                ld      (Row + 7), de
                jr      .has
.code:
                ld      (Row + 3), bc
                ld      hl, -1
                ld      (Row + 5), hl
                ld      (Row + 7), hl
.has:
                ld      a, (Ln)
                cp      4
                ld      a, 0
                rla                             ; 1 if type < 4
                ld      (Thas), a
                ret

;  the data block of HL bytes that follows a header, and its checksum
;  (MDR-TFILE)
Tfile:
                ld      (Tu), hl
                ld      a, (Thas)
                xor     1
                ld      (Skip), a
                jr      nz, .go
                ld      de, Want
                call    Have
                jr      z, .go
                ld      a, 1
                ld      (Skip), a
                ld      a, (Dry)
                and     a
                jr      nz, .go
                call    Warn_Name
                ld      hl, Txt_There
                call    Type_Z
.go:
                ld      a, (Skip)
                and     a
                jr      nz, .data
                ld      hl, 0
                ld      (Fill), hl
                ld      (Recn), a
                ld      hl, Row
                ld      bc, 9
                call    Puts
.data:
                ld      a, 255
                ld      (Tx), a
                ; u bytes of a data block, to the cartridge unless they
                ; are to be skipped (MDR-TDATA)
.block:
                ld      hl, (Tu)
                ld      a, h
                or      l
                jr      z, .sum
                ld      de, 512
                call    Min
                ld      b, h
                ld      c, l
                ld      hl, In
                call    HR
                ld      a, d
                or      e
                jr      z, .sum
                ld      hl, (Tu)
                and     a
                sbc     hl, de
                ld      (Tu), hl
                ld      b, d
                ld      c, e
                push    bc
                ld      hl, In
                call    Xor_Tx
                pop     bc
                ld      a, (Skip)
                and     a
                jr      nz, .block
                ld      hl, In
                call    Puts
                jr      .block
.sum:
                ld      hl, In
                ld      bc, 1
                call    HR
                ld      a, d
                or      e
                ld      a, (In)
                call    nz, Tchk
                ld      a, (Skip)
                and     a
                call    z, Eof
                xor     a
                ld      (Thas), a
                ret

;  the blocks of the host .TAP, one after the other (MDR-TAPE)
Tape:
                ld      hl, 0
                ld      (Secs), hl
                xor     a
                ld      (Thas), a
.loop:
                ld      hl, In
                ld      bc, 3
                call    HR
                ld      a, e
                cp      3
                ret     nz
                ld      hl, (In)                ; the length of the block
                ld      a, (In + 2)             ; its flag
                and     a
                jr      nz, .data
                ld      de, 19
                sbc     hl, de                  ; carry is 0 from and
                jr      nz, .redo
                call    Thead
                jr      .loop
.redo:
                add     hl, de
.data:
                ld      de, 2
                and     a
                sbc     hl, de
                jr      c, .loop
                call    Tfile
                jr      .loop

;  ______________________________________________________________________
;
;  texts
;
;  The texts printed by Type_Z end with a 0; the error reports (Err_*)
;  with bit 7 set on the last character: [API] that is how NextBASIC
;  finds the end of a custom error message.

;  the commands: the name, bit 7 on its last letter, the routine
Cmd_Tab:
                db      "ca", 't' | $80
                dw      Do_Cat
                db      "sector", 's' | $80
                dw      Do_Sectors
                db      "inf", 'o' | $80
                dw      Do_Info
                db      "ge", 't' | $80
                dw      Do_Get
                db      "dum", 'p' | $80
                dw      Do_Dump
                db      "dump3", '2' | $80
                dw      Do_Dump32
                db      "dumpbloc", 'k' | $80
                dw      Do_Dumpblock
                db      "getta", 'p' | $80
                dw      Do_Gettap
                db      "ta", 'p' | $80
                dw      Do_Tap
                db      "ne", 'w' | $80
                dw      Do_New
                db      "labe", 'l' | $80
                dw      Do_Label
                db      "eras", 'e' | $80
                dw      Do_Erase
                db      "renam", 'e' | $80
                dw      Do_Rename
                db      "cop", 'y' | $80
                dw      Do_Copy
                db      "autoru", 'n' | $80
                dw      Do_Autorun
                db      "noautoru", 'n' | $80
                dw      Do_Noautorun
                db      "fi", 'x' | $80
                dw      Do_Fix
                db      "pu", 't' | $80
                dw      Do_Put
                db      "puttex", 't' | $80
                dw      Do_Puttext
                db      "put3", '2' | $80
                dw      Do_Put32
                db      "putbloc", 'k' | $80
                dw      Do_Putblock
                db      "putta", 'p' | $80
                dw      Do_Puttap
                db      0

Txt_Help:
                db      ".mdr cart [cat|sectors|info]", $0D
                db      ".mdr cart get|dump|dump32|", $0D
                db      "  dumpblock|gettap name file", $0D
                db      ".mdr cart tap file", $0D
                db      ".mdr cart new|fix", $0D
                db      ".mdr cart label label", $0D
                db      ".mdr cart erase name", $0D
                db      ".mdr cart rename|copy name new", $0D
                db      ".mdr cart autorun name line", $0D
                db      ".mdr cart noautorun name|*", $0D
                db      ".mdr cart put|puttext|put32|", $0D
                db      "  putblock name file", $0D
                db      ".mdr cart puttap file", $0D, 0

Txt_Header:     db      "Header: ", 0
Txt_Wprot:      db      " (write protected)", 0
Txt_Open:       db      " (", 0
Txt_Times:      db      " times)", 0
;  "Actual" one column right of its numbers, unlike MDR-CAT: on 32
;  columns the line wraps after "Addr. ", so the word is not cut in two
Txt_Titles:     db      "Type   Bytes Filename    Addr.  Actual  Vars   Line"
                db      0
Txt_Stitles:    db      "Type   Bytes Filename   Sector used", 0
Txt_Ititles:    db      "Sec Rec Fl Len  Filename", 0
Txt_Kinds:      db      "ProgNumbCharCodeScrnPrnt"
Txt_More:       db      " ... ", 0
Txt_Bad:        db      "Bad!", 0
Txt_Bad_:       db      "Bad ", 0
Txt_Paren:      db      "()", 0
Txt_Dollar:     db      "$()", 0
Txt_Junction:   db      " tape-junction", 0
Txt_Used:       db      " total used  ", 0
Txt_Erased:     db      " total erased", 0
Txt_Badt:       db      " total bad   ", 0
Txt_Free:       db      " total free  ", 0
Txt_K:          db      " K", 0
Txt_Warn:       db      " sectors: "
Txt_Chk:        db      "Checksum error.", 0
Txt_Freew:      db      "Free", 0
Txt_Sect:       db      " sect: ", 0
Txt_Badw:       db      " bad", 0
Txt_Prn:        db      " PRN", 0
Txt_Eof:        db      " EOF", 0
Txt_Freel:      db      " free", 0
Txt_Hd:         db      " hd!", 0
Txt_De:         db      " de!", 0
Txt_Da:         db      " da!", 0
Txt_Record:     db      "record ", 0
Txt_Fixed:      db      " sectors fixed", 0
Txt_There:      db      "is already there", 0
Txt_Notfound:   db      ": not found", 0
Txt_Exists:     db      ": already there", 0
Txt_Scr:        db      $5C, " Screen# "        ; a backslash, 10 bytes
Eol:            db      10

Err_Cmd:        db      "Unknown command; .mdr for hel", 'p' | $80
Err_Args:       db      "Missing argumen", 't' | $80
Err_Mem:        db      "No free memory pag", 'e' | $80
Err_Open:       db      "Cannot open the cartridg", 'e' | $80
Err_Create_C:   db      "Cartridge already exist", 's' | $80
Err_Open_F:     db      "Cannot open the fil", 'e' | $80
Err_Create:     db      "File already exist", 's' | $80
Err_Read:       db      "Read erro", 'r' | $80
Err_Write:      db      "Write erro", 'r' | $80
Err_Seek:       db      "Seek erro", 'r' | $80
Err_Close:      db      "Close erro", 'r' | $80
Err_Full:       db      "Microdrive ful", 'l' | $80
Err_Prog:       db      "Not a progra", 'm' | $80
Err_Break:      db      "D BREAK - CONT repeat", 's' | $80
Err_Rom:        db      "Error in RO", 'M' | $80

;  ______________________________________________________________________
;
;  variables in the 8K, with their first value: they must be right
;  before anything can fail, and the file brings them so.  They are
;  read by Leave after MMU4 is given back, so they cannot be in the
;  page.

Handle:         db      $FF             ; the cartridge, $FF: not open
Ohandle:        db      $FF             ; the host file
Page:           db      0               ; the 8K page we were given
Page_Ok:        db      0               ; ... and we have it
Mapped:         db      0               ; it is in MMU4
Saved_MMU4:     db      0               ; what MMU4 held before
Spun:           db      0               ; a progress mark is on screen
Saved_SP:       dw      0
Saved_IX:       dw      0
Saved_Ch:       dw      0               ; CURCHL while a mark is printed
Err_Msg:        dw      0               ; the error Leave reports, 0 none
Argp:           dw      0               ; where the next argument starts

Code_End:

;  ______________________________________________________________________
;
;  transient area in the 8K, past the end of the code, not saved
;  (SAVEBIN stops at Code_End): the arguments, copied before the page
;  is mapped, and the text of an error naming a file

Argbuf          equ     Code_End        ; 128 bytes
Ebuf            equ     Argbuf + 128    ; a name and a message
Area_End        equ     Ebuf + 40

Code_Size       equ     Code_End - Start
Area_Free       equ     $4000 - Area_End
                DISPLAY ".mdr: code ", /D, Code_Size, " bytes"
                DISPLAY ".mdr: ", /D, Area_Free, " bytes free in 8K"
                ASSERT  Area_End <= $4000

;  ______________________________________________________________________
;
;  the page, at $8000-$9FFF while a command runs
;
;  Map first, so that it starts on a multiple of 256 ($8000): Free_Q
;  and Keep reach "sector number n" as H = high Map, L = n.  The
;  variables are set by Scan and the commands before they are read.

Map             equ     DATA            ; entry of each sector number
Tab             equ     Map + 256       ; 254 entries of 16 bytes
Buf             equ     Tab + 16 * NSECT ; a sector, and one byte more
Flg             equ     Buf + SECT + 1  ; 254 flags, then 254 groups
Labs            equ     Flg + 2 * NSECT ; 8 slots of 12 bytes
In              equ     Labs + 8 * 12   ; a block of the host file
Ln              equ     In + 512        ; a line of text
Row             equ     Ln + 256        ; a line of 32 bytes
Fname           equ     Row + 32        ; the cartridge, z-string
Host            equ     Fname + 64      ; the host file, z-string
Wbuf            equ     Host + 64       ; a word of the arguments
Want            equ     Wbuf + 64       ; the file at hand, 10 bytes
To              equ     Want + 10       ; the new name, 10 bytes
Hdr8            equ     To + 10         ; +3DOS header of F_OPEN
Mlab            equ     Hdr8 + 8        ; the label, 10 bytes
Digits          equ     Mlab + 10
Digits_End      equ     Digits + 10

N               equ     Digits_End      ; entries read
Nlab            equ     N + 1           ; labels met
Ml              equ     Nlab + 1        ; slot of the label met most often
Maxh            equ     Ml + 1          ; highest sector number
Wp              equ     Maxh + 1        ; write-protect byte
Dbad            equ     Wp + 1          ; data checksum of Buf is wrong
St              equ     Dbad + 1        ; status looked for
Cur             equ     St + 1
Cur2            equ     Cur + 1
Ii              equ     Cur2 + 1        ; entry at hand
K               equ     Ii + 1          ; kind of the file at hand
Kk              equ     K + 1
Rk              equ     Kk + 1
Sel             equ     Rk + 1          ; groups listed
Prev            equ     Sel + 1         ; entry listed last, 255 none
Best            equ     Prev + 1
Pad             equ     Best + 1        ; padding of a number
Tf              equ     Pad + 1         ; Totals: the erased line too
Fi              equ     Tf + 1          ; For_Each: the entry
Fmask           equ     Fi + 1          ; flags of an entry, masked
Mode            equ     Fmask + 1       ; see Extract and Putfile
Rr              equ     Mode + 1        ; a record number
Rr2             equ     Rr + 1
Rmax            equ     Rr2 + 1         ; highest record number of Want
Headp           equ     Rmax + 1        ; head of the next free sector
Ff              equ     Headp + 1       ; Flush: 2 if the last sector
Rf              equ     Ff + 1          ; RECFLG of the sectors put
Recn            equ     Rf + 1          ; record number being filled
Dry             equ     Recn + 1        ; first pass: only counting
Wascr           equ     Dry + 1         ; the last byte was a CR
Cbyte           equ     Wascr + 1       ; the byte Put1 puts
Tx              equ     Cbyte + 1       ; running xor of a tape block
Thas            equ     Tx + 1          ; a header came for the data
Skip            equ     Thas + 1        ; the data are not put
Warn            equ     Skip + 1        ; sectors with a wrong checksum
Last            equ     Warn + 2
Best16          equ     Last + 2
Ent             equ     Best16 + 2      ; Iline: the entry
Fcall           equ     Ent + 2         ; For_Each: the routine
Lcall           equ     Fcall + 2       ; List: the routine
Pcall           equ     Lcall + 2       ; Two_Pass: the routine
Left            equ     Pcall + 2       ; bytes still to write
Rn              equ     Left + 2        ; bytes in Row, or in Ln
Rows            equ     Rn + 2          ; lines done
Pa              equ     Rows + 2        ; Puts and Rows_W: where
Pn              equ     Pa + 2          ; ... and how many
Ta              equ     Pn + 2          ; Text and Chs: where
Tn              equ     Ta + 2          ; ... and how many
Fill            equ     Tn + 2          ; bytes in the sector filled
Secs            equ     Fill + 2        ; sectors done
Pend            equ     Secs + 2        ; empty lines still to put
Scrn            equ     Pend + 2        ; the screen putblock is at
Fixed           equ     Scrn + 2        ; sectors fixed
Tu              equ     Fixed + 2       ; bytes of a tape block
Acc             equ     Tu + 2          ; 32 bits
Sz              equ     Acc + 4         ; 32 bits
Er              equ     Sz + 4          ; 32 bits: erased bytes
Data_End        equ     Er + 4

                DISPLAY ".mdr: page used up to ", /H, Data_End
                ASSERT  low Map == 0
                ASSERT  Data_End <= STACK_TOP - 1024 ; 1K for the stack

                ; the file: from Start to Code_End, nothing else
                SAVEBIN "output/mdr", Start, Code_End - Start
