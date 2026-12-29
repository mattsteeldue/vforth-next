\
\ UART-RX-BLOCK.f
\

NEEDS UART-SYS

\ _________________________________________________________
\
\ Copy to address  a  the bytes already waiting in the Rx buffer of the
\ selected UART, n1 at most.  n2  is how many they were, 0 if none.
\
\ It never waits: when to give up is for the caller to say, in Forth.
\ Unlike UART-RX-BURST it does not stop at a byte $00, so it can carry
\ binary data, and it leaves the interrupts on.
\ A byte takes 95 T, 3.4 us at 28 MHz, and one arrives every 87 us at
\ 115200 baud: the 512 bytes buffer is emptied faster than it fills.
\
CODE UART-RX-BLOCK ( a n1 -- n2 )
    $D9 C,              \ exx           \ BC and DE are Forth's IP and RP
    $D1 C,              \ pop  de       \ n1, the bytes still wanted
    $E1 C,              \ pop  hl       \ a
    $D5 C,              \ push de       \ kept to compute n2 at the end
                        \ loop:
    $7A C,              \ ld   a, d
    $B3 C,              \ or   e
    $28 C, $10 C,       \ jr   z, end   \ got them all
    $01 C, UART-TX-PORT , \ ld bc, $133B
    $ED C, $78 C,       \ in   a, (c)   \ bit 0 = a byte is waiting
    $1F C,              \ rra
    $30 C, $08 C,       \ jr   nc, end  \ buffer empty
    $04 C,              \ inc  b        \ $143B, the Rx port
    $ED C, $78 C,       \ in   a, (c)
    $77 C,              \ ld   (hl), a
    $23 C,              \ inc  hl
    $1B C,              \ dec  de
    $18 C, $EC C,       \ jr   loop
                        \ end:
    $E1 C,              \ pop  hl       \ n2 = n1 - bytes still wanted
    $B7 C,              \ or   a        \ no borrow into sbc
    $ED C, $52 C,       \ sbc  hl, de
    $E5 C,              \ push hl
    $D9 C,              \ exx
    $DD C, $E9 C,       \ jp   (ix)
SMUDGE
