;  ______________________________________________________________________
;
;  mdr.asm  --  .MDR  dot-command for NextZXOS
;
;  v-Forth 1.8 companion tool - build 2026-11-03
;  MIT License (c) 1990-2026 Matteo Vitturi
;
;  Phase 1: the catalogue of a ZX Microdrive cartridge image.
;
;      .mdr M2.MDR
;
;  prints the same text as  MDR-CAT M2.MDR  of lib/MDR.f (itself a port of
;  mdr.pl, https://github.com/mattsteeldue/zxmdr): label, files in name
;  order, bad sectors, totals. Plan and next phases in
;  planners/MDR-DOT-PLAN.md.
;
;  Memory: everything lives in the 8K the dot-command is loaded in,
;  $2000-$3FFF: the code, then a table of 254 entries of 16 bytes, the
;  sector buffer, the flags and the labels (about 5.5K).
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
;  readable version, and the two must print the same catalogue, byte
;  for byte.  The dot-command conventions (entry in HL, Fc=1 + A=0 +
;  HL for an error, HL for IX in the hooks, rst $10 to print) are
;  explained at the top of mdv.asm, and come from the official
;  "NextZXOS and esxDOS APIs" (doc/NextZXOS_and_esxDOS_APIs.md); the
;  comments marked [API] repeat it.
;
;  The work is done in two passes.
;
;   1. Scan: the file is read once, sector after sector, and each
;      sector is distilled into an entry of 16 bytes of the table Tab:
;      its number, its status (free, used, bad) and its descriptor.
;      543 bytes become 16: the 254 sectors fit in 4K, and the 8K of
;      the dot are enough for everything.
;
;   2. The catalogue: from then on every question is asked of the
;      table, not of the file ("how many sectors bear this name?",
;      "which is record 0 of this file?").  There is no index: each
;      question is a loop over the 254 entries, sometimes a loop in a
;      loop.  At 254 entries that is quick enough, and it costs no
;      memory.  The file is read again only for the 9-byte header at
;      the start of each file (Detail, with F_SEEK).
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
F_OPEN          equ     $9A
F_CLOSE         equ     $9B
F_READ          equ     $9D
F_SEEK          equ     $9F

CHANS           equ     $5C4F           ; channel table (system variables)
CURCHL          equ     $5C51           ; current channel

                org     $2000           ; [API] where a dot always runs

;  ______________________________________________________________________
;
;  entry: HL = the arguments, ended by $0D, ':' or $00 (0 if none)
;
;  The whole program in a few calls: open, scan, then the catalogue
;  in its parts (header, files, bad sectors, totals), close.

Start:
                ; SP kept, so that Fail can return from any depth by
                ; putting it back; IX kept, as the hooks and Num use it
                ld      (Saved_SP), sp
                ld      (Saved_IX), ix
                ld      a, h
                or      l
                jr      z, Usage
                ld      de, Fname
                call    Get_Word
                jr      z, Usage

                ; no CHAN-OPEN: the catalogue goes to the stream already
                ; selected, the screen or whatever it was redirected to
                call    Open
                call    Scan
                call    Header
                call    Cr
                ld      hl, Txt_Titles
                call    Type_Z
                ld      a, 1                    ; group: the files
                call    List
                call    Cr
                call    Bads
                call    Totals
                call    Close
                call    Cr
                ld      ix, (Saved_IX)
                and     a                       ; Fc=0: no error
                ret

Usage:
                ld      hl, Err_Usage
;  give up: close the cartridge, error message at HL (bit 7 on its end)
Fail:
                push    hl
                call    Close
                pop     hl
                ld      sp, (Saved_SP)
                ld      ix, (Saved_IX)
                xor     a                       ; A=0, Fc=1: HL is the text
                scf
                ret

;  ______________________________________________________________________
;
;  command line

;  copy the next blank-delimited word at HL into a z-string at DE,
;  63 bytes at most; HL left past it. Z if there was none.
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

;  [API] F_OPEN: A = drive ('*' the default), name in HL (IX), B =
;  mode ($01: read an existing file), DE = an 8-byte header buffer
;  (used only with mode $40, given all the same).  (C gets a copy of
;  B: not needed by the call, harmless)
Open:
                ld      hl, Fname
                push    hl
                pop     ix
                ld      a, '*'
                ld      b, 1                    ; read
                ld      c, b
                ld      de, Hdr8
                rst     $08
                db      F_OPEN
                ld      hl, Err_Open
                jr      c, Fail
                ld      (Handle), a
                ret

;  (Handle is $FF when no file is open: safe to call twice)
Close:
                ld      a, (Handle)
                inc     a
                ret     z                       ; not open
                dec     a
                rst     $08
                db      F_CLOSE
                ld      a, $FF
                ld      (Handle), a
                ret

;  read BC bytes into HL; DE = bytes read
;  [API] F_READ returns the count in BC and in DE: fewer than asked
;  is not an error, it is the end of the file
Read:
                push    hl
                pop     ix
                ld      a, (Handle)
                rst     $08
                db      F_READ
                ret     nc
                ld      hl, Err_Read
                jr      Fail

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
                ld      hl, 0
                push    hl
                pop     ix                      ; from the start
                ld      a, (Handle)
                rst     $08
                db      F_SEEK
                ret     nc
                ld      hl, Err_Seek
                jp      Fail

;  ______________________________________________________________________
;
;  checksums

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

;  the 14 bytes at HL do not match the checksum after them: NZ
;  (the header, bytes 0-13 then HDCHK; the descriptor, 15-28 then
;  DESCHK: both are 14 bytes followed by their checksum)
Chk14:
                ld      bc, 14
                call    Sum255
                cp      (hl)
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
                xor     a
.xor:
                xor     (hl)
                inc     hl
                dec     bc
                ld      d, a
                ld      a, b
                or      c
                ld      a, d
                jr      nz, .xor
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
Keep:
                ld      (Cur), a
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
                ld      hl, Flg
                add     a, l
                ld      l, a
                jr      nc, .nc
                inc     h
.nc:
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
                ld      de, Flg + 1
                ld      bc, 2 * NSECT - 1
                ld      (hl), a                 ; fill: a 0, then ldir
                ldir                            ; copies it along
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
;  backspace, so the catalogue starts where the mark was
;  (A and 6 is 0, 2, 4 or 6, changing every second sector; ')' + that
;  is ')', '+', '-', '/': a turning bar, more or less)
Spin:
                and     6
                add     a, ')'
                jr      Mark_On_Screen

;  wipe the last mark, as MDR-UNSPIN
Unspin:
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
                ld      b, 10
.blank:
                ld      (hl), ' '
                inc     hl
                djnz    .blank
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
                call    Entry
                inc     hl
                inc     hl
                inc     hl
                ld      a, (hl)                 ; +3: RECNUM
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
                ld      a, c
                call    Entry
                ld      de, 4
                add     hl, de
                ld      e, (hl)
                inc     hl
                ld      d, (hl)
                call    Acc_Add
.next:
                inc     c
                jr      .loop
.done:
                ld      hl, (Acc)
                ld      de, (Acc + 2)
                ret

;  Acc += DE
;  (Acc is 32 bits: the carry of the low half goes into the high one)
Acc_Add:
                ld      hl, (Acc)
                add     hl, de
                ld      (Acc), hl
                ret     nc
                ld      hl, (Acc + 2)
                inc     hl
                ld      (Acc + 2), hl
                ret

;  HL = group byte of entry A
;  (the second half of Flg: 254 group bytes after the 254 flags)
Grp:
                ld      hl, Flg + NSECT
                add     a, l
                ld      l, a
                ret     nc
                inc     h
                ret

;  choose the entry that stands for each file: record 0, or the first
;  entry of a file that has lost it (group 1, or 2 if 0 bytes long);
;  and the first entry of each erased file (group 4)
;
;  The groups are bits, so that List can ask for several at once with
;  a mask (Sel).  Phase 1 lists group 1 only; 2 and 4 are marked for
;  the phases to come.  An erased file is one whose sectors were
;  freed: their descriptors still bear the name.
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

;  DEHL as decimal, right aligned in C columns, padded with A
;
;  Division by 10 of a 32-bit number, one bit at a time (long
;  division, as on paper but in base 2): shift DEHL left into A; when
;  A reaches 10, take 10 off and set the quotient bit, which goes
;  into bit 0 of L, just freed by the shift.  After 32 bits DEHL is
;  the quotient and A the remainder: the last digit.  The digits come
;  last first, so they are stored backwards from Digits_End (IX).
Num:
                ld      (Pad), a
                push    bc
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
                ld      a, ' '
                jr      Num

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

;  the kind A, 0-5, as 4 letters
;  (one string, "ProgNumbCharCodeScrnPrnt": kind A starts at A*4)
Type_Kind:
                add     a, a
                add     a, a
                ld      hl, Txt_Kinds
                add     a, l
                ld      l, a
                jr      nc, .nc
                inc     h
.nc:
                ld      b, 4
.loop:
                ld      a, (hl)
                call    Emit
                inc     hl
                djnz    .loop
                ret

;  ______________________________________________________________________
;
;  the catalogue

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

;  list in name order the files of the groups in A, a line each
List:
                ld      (Sel), a
                ld      a, 255
                ld      (Prev), a
.loop:
                call    Next
                cp      255
                ret     z
                push    af
                call    Line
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
                ld      d, l                    ; DEHL = count * 512
                ld      e, h
                ld      h, l
                ld      l, 0
                ld      a, h
                add     a, a
                ld      h, a
                rl      e
                ld      a, e
                ld      d, 0
                ld      e, a
                ld      c, 8
                call    Num32
                call    Space
                ld      a, (Ii)
                call    Name
                jp      Type_Name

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
                call    Space
                ld      a, (Ii)
                call    Name
                jp      Type_Name

;  one line of the catalogue: the file that entry A stands for
;
;  The columns of Txt_Titles: Type, Bytes and Filename always; then by
;  kind: Addr. and Actual (the true size); for a program also Vars and
;  Line; for an array its name, A() or A$(); for Prnt nothing more.
;  A file without record 0 shows its sector numbers instead.
Line:
                ld      (Ii), a
                call    Cr
                ld      a, (Ii)
                call    Entry
                inc     hl
                inc     hl
                inc     hl
                ld      a, (hl)                 ; RECNUM
                and     a
                jr      z, .file
                call    Lost
                call    Space
                ld      a, 1
                ld      (St), a
                jp      Sects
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
                jr      z, .done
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
.done:
                ; HL * 512, HL < 256
                ; (L into H is *256; add hl,hl is *2, its carry into E)
                ld      h, l
                ld      l, 0
                ld      de, 0
                add     hl, hl
                rl      e
                ret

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

;  the totals
;  (used: the bytes of data, the sum of RECLEN; bad and free: 512 a
;  sector; then the warnings, if any)
Totals:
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
                jr      nz, .next
                ld      a, c
                call    Entry
                ld      de, 4
                add     hl, de
                ld      e, (hl)
                inc     hl
                ld      d, (hl)
                call    Acc_Add
.next:
                inc     c
                jr      .loop
.used:
                ld      hl, (Acc)
                ld      de, (Acc + 2)
                ld      bc, Txt_Used
                call    Total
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

;  ______________________________________________________________________
;
;  texts
;
;  The texts printed by Type_Z end with a 0; the error reports (Err_*)
;  with bit 7 set on the last character: [API] that is how NextBASIC
;  finds the end of a custom error message.

Txt_Header:     db      "Header: ", 0
Txt_Wprot:      db      " (write protected)", 0
Txt_Open:       db      " (", 0
Txt_Times:      db      " times)", 0
Txt_Titles:     db      "Type   Bytes Filename    Addr. Actual   Vars   Line"
                db      0
Txt_Kinds:      db      "ProgNumbCharCodeScrnPrnt"
Txt_More:       db      " ... ", 0
Txt_Bad:        db      "Bad!", 0
Txt_Bad_:       db      "Bad ", 0
Txt_Paren:      db      "()", 0
Txt_Dollar:     db      "$()", 0
Txt_Junction:   db      " tape-junction", 0
Txt_Used:       db      " total used  ", 0
Txt_Badt:       db      " total bad   ", 0
Txt_Free:       db      " total free  ", 0
Txt_K:          db      " K", 0
Txt_Warn:       db      " sectors: Checksum error.", 0

Err_Usage:      db      "Usage: .mdr cartridge.md", 'r' | $80
Err_Open:       db      "Cannot open the cartridg", 'e' | $80
Err_Read:       db      "Read erro", 'r' | $80
Err_Seek:       db      "Seek erro", 'r' | $80

;  ______________________________________________________________________
;
;  variables
;
;  These four are in the file, with their first value: Handle must be
;  $FF before anything can fail, and the file brings it so.  (mdv.asm
;  does the other way: no bytes in the file, set at Start)

Handle:         db      $FF
Saved_SP:       dw      0
Saved_IX:       dw      0
Saved_Ch:       dw      0               ; CURCHL while a mark is printed

Code_End:

;  ______________________________________________________________________
;
;  transient area, not saved: past the end of the code, within $3FFF
;
;  SAVEBIN stops at Code_End: these take no room in the file and start
;  with whatever is in memory; Scan and the routines set them before
;  reading them.  The big ones last: Labs, Flg, Buf, the table Tab.
;  The ASSERT stops the build if they run past the 8K.

N               equ     Code_End        ; entries read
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
Warn            equ     Pad + 1         ; sectors with a wrong checksum
Last            equ     Warn + 2
Best16          equ     Last + 2
Acc             equ     Best16 + 2      ; 32 bits
Sz              equ     Acc + 4         ; 32 bits
Mlab            equ     Sz + 4          ; the label, 10 bytes
Fname           equ     Mlab + 10       ; the cartridge, z-string
Hdr8            equ     Fname + 64      ; +3DOS header buffer of F_OPEN
Digits          equ     Hdr8 + 8
Digits_End      equ     Digits + 10
Labs            equ     Digits_End      ; 8 slots of 12 bytes
Flg             equ     Labs + 8 * 12   ; 254 flags, then 254 groups
Buf             equ     Flg + 2 * NSECT ; a sector
Tab             equ     Buf + SECT + 1  ; 254 entries of 16 bytes
Area_End        equ     Tab + 16 * NSECT

Code_Size       equ     Code_End - Start
Area_Free       equ     $4000 - Area_End
                DISPLAY ".mdr: code ", /D, Code_Size, " bytes"
                DISPLAY ".mdr: ", /D, Area_Free, " bytes free in 8K"
                ASSERT  Area_End <= $4000

                ; the file: from Start to Code_End, nothing else
                SAVEBIN "output/mdr", Start, Code_End - Start
