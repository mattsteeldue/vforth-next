\
\ system-up.f
\
.( SYSTEM-UP )
\
\ SYSTEM-UP ( -- )
\ Undo SYSTEM-DOWN: stacks, user variables and block buffers go back
\ below $E000, on MMU6, which must hold vForth's own page again.
\ See inc/system-relocate.f.
\
NEEDS SYSTEM-RELOCATE

: SYSTEM-UP ( -- )  $E000 SYSTEM-RELOCATE ;
