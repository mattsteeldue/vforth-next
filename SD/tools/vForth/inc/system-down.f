\
\ system-down.f
\
.( SYSTEM-DOWN )
\
\ SYSTEM-DOWN ( -- )
\ Move stacks, user variables and block buffers below $C000: MMU6, the
\ 8K from $C000 to $DFFF, is left free. Nothing to do if they are there,
\ or lower: lib/OVERLAY.f puts LIMIT at $BFF0 and uses what is above.
\ See inc/system-relocate.f.
\
NEEDS SYSTEM-RELOCATE

: SYSTEM-DOWN ( -- )
    $C000 LIMIT @ U< IF  $C000 SYSTEM-RELOCATE  THEN ;
