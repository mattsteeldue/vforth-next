mdr.drv + .mdv -- the Microdrive channel for NextBASIC
======================================================

A NextZXOS driver and a dot-command for the ZX Spectrum Next that open
a text file inside a ZX Microdrive cartridge image, a .MDR file, as
OPEN #4;"m";1;"name" did on a 48K Spectrum with an Interface 1; then
PRINT #, INPUT # and CLOSE # work as they did there.

    nextzxos/mdr.drv   the driver, 2533 bytes (2026-12-05)
    dot/mdv            the dot-command, 1518 bytes (2026-12-19)
    cartridges/M1.MDR  a cartridge to try it on
    demo.bas           a demo program (demo.txt: its listing)
    phonebook.bas      a phone book in update mode (phonebook.txt)
    mdr-drv.gde        this guide for NextGuide: copy it to C:/docs/guides,
                       then .guide mdr-drv
    src/               the sources

Z80N machine code. By Matteo Vitturi, from the MDR module of vForth
Next and mdr.pl (https://github.com/mattsteeldue/zxmdr).
MIT License.


Install
-------

Copy mdr.drv to the C:/nextzxos folder of the SD card and mdv to
C:/dot. Then, once per session (or in your autoexec):

    .install /nextzxos/mdr.drv

The driver takes 18 8K pages of RAM (144K): one for its code, 17 for
the cartridge, which lives entirely in memory while it is inserted.


Use
---

    .mdv insert M1.MDR           put the cartridge in the drive
    OPEN #4,"D>M>notes"          open the file "notes"
    PRINT #4;"a line"            write
    CLOSE #4
    .mdv eject                   write the cartridge back to the SD

and to read it back:

    10 OPEN #4,"D>M>notes"
    20 INPUT #4; LINE a$: PRINT a$: GO TO 20

which ends with "End of file", as on the Interface 1.
INKEY$ #4 reads one character at a time, and NEXT #4 one byte: past
the end they too stop with "End of file", not with an empty string.

Use INPUT #n; LINE a$, not INPUT #n;a$: without LINE NextBASIC, as
the 48K ROM did, reads the line as a string expression, and plain
text gives "Nonsense in BASIC".

The channel is "D>M>" instead of "m";1; because that is how NextBASIC
opens a channel to a driver. Only one cartridge at a time, so there
is no drive number. File names are 1 to 10 characters and must match
exactly, capitals included, as on the Interface 1.

To read and write the same file through one channel, open it for
update with "D>M>U>name": see "Beyond the Interface 1".


The rules of the Interface 1
----------------------------

- A file that exists is opened for reading, one that does not for
  writing: no appending, no reading and writing together (the
  update mode, under "Beyond the Interface 1", does both).
- Only PRINT files, the ones written through OPEN #: a program or
  bytes saved with SAVE *"m" cannot be opened ("Wrong file type").
- A write-protected cartridge cannot be written to.
- The file is written as the Interface 1 wrote it, in records of 512
  bytes: a cartridge written here can be read by a 48K Spectrum with
  an Interface 1 (tested with the Z80 emulator by Gerton Lunter), and
  a file written there can be read here.

Up to four channels may be open at once, on different files.


Beyond the Interface 1
----------------------

    OPEN #5,"D>M>U>notes"

opens "notes" for update, that is read-write (it is created empty if
missing): INPUT # and PRINT # on the same channel, at the same
position, and

    GO TO #5,n          move to byte n (0 to the size: the size appends)
    RETURN #5 TO p      the current position
    DIM #5 TO s         the size

PRINT # overwrites in place, and at the end of the file makes it
longer; a file is never shortened. RETURN # and DIM # work on files
opened for reading too, GO TO # as well.

If a sector of the file is lost, reading stops there with "End of
file", while DIM # still counts all that is left. So, at the end of a
file, RETURN # less than DIM # means that a part is missing. (If it is
the last sector that is lost, the two are equal: that does not show.)

A file open for update cannot be opened again, either for reading or
for update ("File in use"), and a file open for reading cannot be
opened for update.


Nothing is on the SD card until .mdv eject
------------------------------------------

The driver works on the copy in memory, as the Interface 1 worked on
the tape. The .MDR file on the SD card changes only with

    .mdv eject          written back if changed, then taken out

A reset, or switching off, before .mdv eject loses what was written,
as pulling a cartridge out of the drive before CLOSE # did. For this
reason .uninstall refuses ("Driver in use") while a channel is open or
the cartridge has changes that were not ejected.

    .mdv                what is inserted, whether it changed, how many
                        channels are open, the last error
    .mdv discard        take the cartridge out, losing the changes

.mdv insert, eject and discard refuse while a channel is open
("Close the channels first"), and insert refuses over a changed
cartridge ("Changed: eject or discard first"). The image must be a
real .MDR file: 137923 bytes exactly.


The demo
--------

cartridges/M1.MDR is a real cartridge (v-Forth 1.6 for the Spectrum
with Interface 1, and the author's Microdrive tools) with two PRINT
files added, one from each side:

    hello    399 bytes, written on the Next by this driver, then
             partly rewritten in update mode ("LINE 1")
    prova    18 bytes, written by an Interface 1 (Gerton Lunter's
             Z80 emulator): "riga uno", "riga due"

Copy demo.bas next to M1.MDR, then:

    .install /nextzxos/mdr.drv
    LOAD "demo.bas": RUN

It reads both files, writes a new one and reads it back, shows the
.mdv status, and ends with .mdv discard: the cartridge on the SD card
is left as it was. Change the last line to .mdv eject to keep the
new file. The .mdr dot-command lists the cartridge's catalogue.


The phone book
--------------

phonebook.bas keeps a phone book in one file of the cartridge,
opened for update: it inserts, updates, deletes, selects and lists
records, each read and rewritten in place, which the Interface 1
could not do.

    .install /nextzxos/mdr.drv
    .mdv insert M1.MDR
    LOAD "phonebook.bas": RUN

The file "phonebook" is created empty the first time. After Q,
.mdv eject keeps the records on the SD card, .mdv discard drops
them. The program works in LAYER 1,2 with characters 6 pixels wide,
85 columns, so that a record fits on one line.

How: the file is a row of records of 80 bytes, 79 characters and
the CR that PRINT # puts after them. Record i starts at byte
(i-1)*80, so GO TO #5,(i-1)*80 gets there at once, INPUT #5; LINE
reads it and PRINT #5 overwrites it. A file is never shortened, so
delete marks the first character with "*" and insert reuses the
first deleted record. The listing explains the rest, in the notes
from line 9100 (phonebook.txt is the same program as text).


Errors
------

NextZXOS has few messages for a driver: every error of OPEN # becomes
"Invalid filename", every error of PRINT # or INPUT # "Invalid I/O
device" (or "End of file"). The true reason is kept, and .mdv shows
it on its "Last error:" line:

    No cartridge                no .mdv insert yet
    Bad file name               empty, or longer than 10 characters
    Wrong file type             not a PRINT file
    Write protected             the cartridge is protected
    Microdrive full             no free sector left
    File in use                 see "Beyond the Interface 1"
    File damaged                records without their record 0
    Too many channels           four are open already
    Writing to a 'read' file    PRINT # on a file opened for reading
    Reading a 'write' file      INPUT # on a file opened for writing
    No such channel

A full cartridge makes PRINT # fail, never CLOSE #: every channel
that writes keeps one free sector for its last record.


Source
------

src/mdr_drv.asm and src/mdv.asm, for SjASMPlus (1.18 or later), each
built from a folder that has an output subfolder:

    sjasmplus --zxnext --lst=mdr_drv.lst mdr_drv.asm
    sjasmplus --zxnext --lst=mdv.lst mdv.asm

The .MDR format and the layout of the driver in memory are described
at the top of mdr_drv.asm. To read the catalogue of a cartridge, see
the .mdr dot-command (the "dot-command-microdrive-cruncher" package).

vForth Next, the Forth system it comes from:
https://github.com/mattsteeldue/vforth-next
