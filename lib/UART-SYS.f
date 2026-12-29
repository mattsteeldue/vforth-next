\
\ UART-SYS.f
\

\ This file is to be included by RPi0 prviding some
\ constants and variable useful to customize
\ _________________________________________________________
\

CREATE UART-SYS

\ system variables alias
\ 
$5C08 CONSTANT UART-LASTK 
$5C78 CONSTANT UART-FRAMES
$5C6A CONSTANT UART-FLAGS2

\ Uart hardware I/O ports
\
$143B CONSTANT UART-RX-PORT \ Read from UART
$133B CONSTANT UART-TX-PORT \ Write to  UART
$153B CONSTANT UART-CT-PORT \ Control UART
$163B CONSTANT UART-FW-PORT \ Flow-setup UART

\ Uart burst-read timeout and chunk-length
\ The waiting loop of UART-RX-BURST takes 566 T-states, 20.2 us at 28 MHz:
\ about 50 units per ms. (Until 2026-12-28 this said 112 T, 250 per ms: the
\ loop before the djnz delay and the border colours were added to it.)
\ Defaults as follows
\ - Timeout for the first byte       50000, about 1 s.
\ - Timeout for the subsequent bytes 12500, about 250 ms.
\ This means we expect RPi0 to reply within 1 s to any command we issue
\ and any subsequent delay greater than 250 ms ends output collection.
\ The successful runs on the real Next were made with these values.
\
VARIABLE UART-1ST-TIMEOUT    50000 UART-1ST-TIMEOUT !
VARIABLE UART-2ND-TIMEOUT    12500 UART-2ND-TIMEOUT !
VARIABLE UART-CHUNK-LEN       8192 UART-CHUNK-LEN   !

\ address at MMU7 usually 8k-page #1 is free for use
\
$E000 CONSTANT UART-BUFF

\ keep current escape-sequence status
VARIABLE UART-ESCAPE-STATUS 

\ two bytes representing two characters, i.e. the state of a flashing cursor
VARIABLE UART-CURSOR-FACE    
VARIABLE UART-CURSOR-PHASE   $20 UART-CURSOR-PHASE !
