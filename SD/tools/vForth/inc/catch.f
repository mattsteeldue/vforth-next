\
\ catch.f
\
.( CATCH )
\  
\ With lib/OVERLAY.f loaded one line more is compiled. THROW does not
\ come back here: it returns to the caller of CATCH, from any depth, and
\ skips the exits of the overlays in between, that would have put back
\ the page of the caller. So that page is left on the Return Stack,
\ under the address of OVL-EXIT-PTR: the EXIT of CATCH, or of THROW, goes
\ there first, as at the end of an exported word, and (OVL-EXIT) maps
\ the page and returns to the caller. OVL-EXIT-PTR is not in the window, so
\ CATCH may be loaded inside an overlay too.
\
\ The two lines between [ and ] emulate [IF], that vForth has not: "if
\ OVERLAY is there, compile the rest of the line". -FIND leaves xt b tf,
\ or a lone 0; what is executed then is NOOP, or \ that skips the rest
\ of the line: a program without overlays has nothing more.
\
: CATCH ( xt -- n | ff )
  [ -FIND OVERLAY 0=  ' \ ' NOOP - AND  ' NOOP +
  EXECUTE  2DROP ]  OVL-PAGE-PTR C@ >R  OVL-EXIT-PTR >R  [
  ]
  SP@       >R           \ xt   save data stack pointer
  HANDLER @ >R           \ xt   and previous handler
  RP@ HANDLER !          \ xt   set current handler
  EXECUTE                \      execute returns if no THROW
  R> HANDLER !           \      restore previous handler
  R> DROP                \      discard saved data stack ptr
  0                      \ ff
;

