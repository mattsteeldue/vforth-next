//  ______________________________________________________________________ 
//
//  L2.asm
// 
//  Level-2 3dos
//  the Forth interpreter, vocabulary, cold/warm start and quit from Forth. 
//  ______________________________________________________________________ 


//  ______________________________________________________________________ 
//
// interpret    --
// This is the text interpreter.
// It executes or compiles, depending on STATE, the text coming from
// current input stream.
// If the word search fails after parsing CONTEXT and CURRENT vocabulary,
// the word is interpreted as numeric and converted, using current BASE,
// leaving on top of stack a single or double precision number, depending 
// on the presence of a decimal point.
// If the number conversion fails, the terminal is notified with ? followed
// by the offending word.
                Colon_Def INTERPRET, "INTERPRET", is_normal
                        
Interpret_Begin:                                        // begin                            
                dw          LFIND                       //      -find
                                                        //      if
                dw          ZBRANCH
                dw          Interpret_Else_1 - $
                dw              STATE, FETCH, LESS      //          state @ <
                                                        //          if   
                dw              ZBRANCH
                dw              Interpret_Else_2 - $
                dw                  COMPILE_XT          //              compile,
                                                        //          else       
                dw              BRANCH
                dw              Interpret_Endif_2 - $
Interpret_Else_2:  
                dw                  EXECUTE, NOOP       //              execute nooop
Interpret_Endif_2:                                      //          endif                
                                                        //      else
                dw          BRANCH
                dw          Interpret_Endif_1 - $
Interpret_Else_1:
                dw              HERE, NUMBER            //          here number
                dw              DPL, FETCH, ONE_PLUS    //          dpl @ 1+
                                                        //          if
                dw              ZBRANCH
                dw              Interpret_Else_3 - $
//              dw                  NMODE, FETCH        //              nmode @
//                                                      //              if
//              dw                  ZBRANCH
//              dw                  Interpret_Endif_4 - $
//              dw                      ONE, ZERO       //                  1 0
//              dw                      TWO_DROP        //                  2drop    
//Interpret_Endif_4:                                      //              endif
                dw                  DLITERAL            //              [compile] dliteral
                                                        //          else
                dw              BRANCH
                dw              Interpret_Endif_3 - $
Interpret_Else_3:
                dw                  DROP                //              drop
                dw                  LITERAL             //              [compile]  literal
Interpret_Endif_3:                                      //          endif                
Interpret_Endif_1:                                      //      endif    
                dw          QSTACK                      //      ?stack
                dw          QTERMINAL                   //      ?terminal
                                                        //      if
                dw          ZBRANCH
                dw          Interpret_Endif_5 - $
                dw              QUIT                    //          quit
Interpret_Endif_5:                                      //      endif
                dw      BRANCH
                dw      Interpret_Begin - $     
                dw      EXIT                            // ;

//  ______________________________________________________________________ 
//
// vocabulary   -- cccc     ( compile time )
// Defining word used in the form   VOCABULARY cccc
// creates the word  cccc  that gives the name to the vocabulary.
// Giving  cccc  makes the vocabulary CONTEXT so its words are executed first
// Giving  cccc DEFINITIONS makes  the vocabulary  CURRENT 
// so new definitions can be inserted in that vocabulary.
                Colon_Def VOCABULARY, "VOCABULARY", is_normal
                
                dw      CREATE

                // dummy word + link part
                dw      LIT, $A081, COMMA       // $81A0 ,
                dw      CURRENT, FETCH          // current @    
                dw      FETCH                   // @
            //  dw      CELL_MINUS              // cell-
                dw      COMMA                   // ,       

                // voc-link part
                dw      HERE                    // here 
                dw      VOC_LINK, FETCH         // voc-link @
                dw      COMMA                   // ,
                dw      VOC_LINK, STORE         // voc-link !
                // DOES part
                dw      C_DOES                  // _does>_
Vocabulary_Does:
          //    nop
                call    Enter_Ptr

                dw      CELL_PLUS               // cell+
                dw      CONTEXT, STORE          // context !
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// forth        --
// Name of the first vocabulary. 
// It makes FORTH the CONTEXT vocabulary. 
// Until new user vocabulary are defined, new colon-definitions becomes
// part of FORTH. It is immediate, so it will executed during the creation
// of a colon definition to be able to select the vocabulary.

                New_Def FORTH, "FORTH", Vocabulary_Does, is_immediate
                
                db      $81, $A0
Forth_Latest_Ptr:                
                dw      Latest_Definition
Voclink_Ptr:                
                dw      0

// ____
// temp_VOC        defl    $                   // save this address
//              org     (Heap_Ptr & $1FFF) + $E000
//              db      $81, $A0
// Forth_Latest_Ptr_HEAP:                
//                 dw      Latest_Definition
// Voclink_Ptr_HEAP:                
//                 dw      0
// Heap_Ptr        defl    $ - $E000           // save current HP
//                 org     temp_VOC
// ____

// Any new vocabulary is structured as follow:
// PFA+0 points to DOES> part of VOCABULARY to perform CELL+ CONTEXT !
// PFA+2 is 81,A0 i.e. a null-word used as LATEST in the new vocabulary
// PFA+4 always contains the LATEST word of this VOCABULARY.
//       at creations it points to the null-word of its parent vocabulary
//       that is normally FORTH, For example ASSEMBLER points FORTH's null-word
// PFA+6 is the pointer that builds up the vocabulary linked list.
//       FORTH has 0 here to signal the end of the list and user's variable
//       VOC-LINK points to PFA+6 of the newest vocabulary created.
//       While FORTH is the only vocabulary, VOC-LINK points to FORTH's PFA+6
//       When ASSEMBLER is created, its PFA+6 points to FORTH's PFA+6, and so on

//  ______________________________________________________________________ 
//
// definitions  --
// Used in the form  cccc DEFINITIONS
// set the CURRENT vocabulary at CONTEXT to insert new definitions in 
// vocabulary cccc.
                Colon_Def DEFINITIONS, "DEFINITIONS", is_normal
                dw      CONTEXT, FETCH          // context @
                dw      CURRENT, STORE          // current !
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// (            -- cccc )
// the following text is interpreted as a comment until a closing ) 
                Colon_Def COMMENT_BRAKET, "(", is_immediate 
                dw      LIT, ")"                // [char] )
                dw      WORD, DROP              // word drop
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// quit         --
// \ Erase the return-stack, stop any compilation and give controlo to the console. No message is issued.
                Colon_Def QUIT, "QUIT", is_normal

                dw      SOURCE_ID, FETCH        // source-id @
                dw      F_CLOSE, DROP           // f_close drop
                dw      ZERO, SOURCE_ID, STORE  // 0 source-id !
                dw      ZERO, BLK, STORE        // 0 blk !
                dw      SQUARED_OPEN            // [compile] [
                                                // begin
Quit_Begin:                                                
                dw      R0, FETCH, RPSTORE      //      r0 @ rp!
                dw      CR                      //      cr
                dw      QUERY                   //      query
Next_Breakpoint_1:
                dw      INTERPRET               //      interpret                                                
                dw      STATE, FETCH, ZEQUAL    //      state @ 0=
                                                //      if
                dw      ZBRANCH
                dw      Quit_Endif - $
                dw          C_DOT_QUOTE 
                db          2, "ok"             //          .( ok)
Quit_Endif:                                     //      else
                                                // again
                dw      BRANCH
                dw      Quit_Begin - $
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// abort        --
                Colon_Def ABORT, "ABORT", is_normal
                dw      S0, FETCH               // s0 @
                dw      BL                      // bl
                dw      OVER, STORE             // over !
                dw      SPSTORE                 // sp!
                dw      DECIMAL                 // decimal
                dw      FORTH                   // [compile] forth
                dw      DEFINITIONS             // definitions

                dw      SQUARED_OPEN            // [compile] [
                dw      R0, FETCH, RPSTORE      //      r0 @ rp!

Autoexec_Ptr:                
                dw      AUTOEXEC                // autoexec, patched to noop
                dw      QUIT                    // quit
//              dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// warm         --
                Colon_Def WARM, "WARM", is_normal
                dw      BLK_INIT                // blk-init
            //  dw      SPLASH                  // splash
            //  dw      LIT, 7, EMIT            // 7 emit
                dw      ABORT                   // abort
            //  dw      EXIT                    // exit

//  ______________________________________________________________________ 
//
// cold         --
                Colon_Def COLD, "COLD", is_normal
                dw      NOOP, NOOP
                dw      LIT, S0_origin          // [ hex $12 +origin ] Literal 
                dw      LIT, USER_Pointer       // [ hex $3E +origin ] literal
                dw      FETCH                   // @
                dw      LIT, 6, PLUS            // 6 +
                dw      LIT, 22                 // 22
                dw      CMOVE
                dw      LIT, Latest_origin      // [ hex 0C +origin ] literal 
                dw      FETCH                   // @
                dw      LIT, Forth_Latest_Ptr   // [ ' forth >body 4 + ] Literal
                dw      STORE                   // ! 
                dw      ZERO, NMODE, STORE      // 0 nmode !
                dw      FIRST, FETCH, DUP       // first @ dup
                dw      USED, STORE             // used !
                dw      PREV, STORE             // prev !
                dw      LIT, 4, PLACE, STORE    // 4 place !
//              dw      LIT, 8
//              dw      LIT, FLAGS2, CSTORE     // 8 5C6A c!
                dw      EMPTY_BUFFERS
                dw      ZERO, BLK, STORE
                dw      ZERO, SOURCE_ID, STORE

                dw      LIT, 26, EMITC    // unlimited scroll
                dw      ZERO, EMITC       

Warm_Start:     dw      WARM
Cold_Start:     dw      COLD      
//              dw      EXIT        


//  ______________________________________________________________________ 

Tools_vForth_Directory
                db      "C:/tools/vForth/", $FF

Saved_Speed:
                db      0
Saved_MMU       db      0,0,0, 0,0,0   // MMU2-MMU7

Saved_Layer:
                db      0           // graphics current mode

Saved_Basic_Add dw      0

//  ______________________________________________________________________
// Routine
// set LAYER B,C
// Input: bc'=$0102 for Layer 1,2
// A standalone dot written by lib/ZAP.f has the byte at Set_Layer+1
// turned into RET: it never changes video mode (planners/DOT-COMPILER-
// PLAN.md, D3), at step 8 nor in BASIC, and the exx is still done.
Set_Layer:
                exx
                ld      de, $01D5
                ld      c, 7
                ld      a, 1
                rst     8
                db      $94
                ret

//  ______________________________________________________________________
// Routine, step 7 of ColdRoutine
// Read from the dot file what follows the 8K loaded by NextZXOS: the heap
// pages from $20 up to Dot_Heap_End (excluded), 8K each through MMU7,
// then Dot_Dict_Len bytes at $8000 (the high core, BACK ... \ of L3.asm,
// and in a ZAP image the user dictionary after it) and Dot_User_Len
// bytes at Dot_User_Addr (the user area). .vforth carries page $20 and
// the high core;
// lib/ZAP.f writes the operands marked Dot_ in the image it saves, at
// fixed distances from ColdRoutine (ASSERTs below).
Load_Segments:
                rst     8
                db      $8D             // M_GETHANDLE
                ld      (Dot_Handle+1), a
                ld      a, $20          // first heap page
Load_Heap_Loop:
                nextreg $57, a
                push    af
                ld      hl, $E000
                ld      bc, $2000
                call    Read_Seg
                pop     af
                inc     a
Dot_Heap_End:   cp      $21             // first page not in the file
                jr      nz, Load_Heap_Loop
                nextreg $57, $20
                ld      hl, $8000
Dot_Dict_Len:   ld      bc, Core_High_Len
                call    Read_Seg
Dot_User_Addr:  ld      hl, 0
Dot_User_Len:   ld      bc, 0
                call    Read_Seg
                ld      a, (Dot_Handle+1)
                rst     8
                db      $9B             // F_CLOSE
                ret
// read BC bytes at HL, none if BC is 0
Read_Seg:
                ld      a, b
                or      c
                ret     z
Dot_Handle:     ld      a, 0            // the handle M_GETHANDLE gave
                rst     8
                db      $9D             // F_READ
                ret

// the distances lib/ZAP.f relies on (ZAP-DOT-...): keep them in step
                ASSERT  ColdRoutine - Set_Layer     == 73
                ASSERT  ColdRoutine - Dot_Heap_End  == 40
                ASSERT  ColdRoutine - Dot_Dict_Len  == 29
                ASSERT  ColdRoutine - Dot_User_Addr == 23
                ASSERT  ColdRoutine - Dot_User_Len  == 20

//  ______________________________________________________________________
WarmRoutine:
ColdRoutine:
//  ______________________________________________________________________ 
// 0.
                ld      (SP_Basic), sp
                ld      sp, $4000               // safe area
                exx
                ld      (Saved_Basic_Add), hl   //  save Basic's h'l' return address
                exx

//  ______________________________________________________________________ 
// 1.
// Accepts one parameter from Basic as the filename to load
// at most Param_Max characters: the rest is dropped, since the bytes after
// them are the startup stack (main.asm, ASSERT on Param_Stack_Room)
                ld      a, h
                or      l
                jr      z, Skip_Parameter

                ld      de, Param_From_Basic
                ld      bc, Param_Max
Parameter_Loop:
                ld      a, (hl)           
                cp      ':'
                jr      z, End_Parameter
                cp      $0D
                jr      z, End_Parameter
                ldi                     // P/V = 0 once BC reaches 0
                jp      pe, Parameter_Loop
End_Parameter:  
                // append 0x00
                xor     a
                ld      (de), a
            //  ld      hl, 0
            //  sbc     hl, bc
            //  ld      a, l
            //  ld      (Len_Filename), a
Skip_Parameter:

//  ______________________________________________________________________ 
// 2. prepare save-area address and hw register port
                ld      hl, Saved_Speed     // save-area
//              ld      bc, $243B               // hw-register port
//  ______________________________________________________________________ 
// 2.1
// ask / read speed and MMU status
                ld      a ,$07                  // read current speed 
                call    Get_MMU_status          // Saved_Speed becomes Saved_MMU
                ld      d, 3                    // set top speed
                or      d                       // reuse data just read
                nextreg 07, a

                ld      e, 6                    // loop limit for six 8k-pages
MMU_read_loop:                
                ld      a, $58                  // MMU2-MMU7 ($52-$57)
                sub     e                       // calculated as difference from $58 ($58-6 ... $58-1)
                call    Get_MMU_status
                dec     e
                jr      nz, MMU_read_loop
//  ______________________________________________________________________ 
// 2.2
// save current LAYER status 

                ld      de, $01D5   // on success set carry-flag  
                ld      c, 7        // necessary to call M_P3DOS
                ld      a, 0        // query current status
                rst     8
                db      $94         // carry flag set on success 

                ld      (Saved_Layer), a     // store after MMUs
//  ______________________________________________________________________ 
// 3.
// Reserve from OS twelve pages from $20 upward.
                call    Restore_Reserve_MMU     // multiple IDE_BANK  !
                
//  ______________________________________________________________________ 
// 4.
// Backup MMU2 content to page $28
                ld      hl, $6000
                ld      de, $4000
                call    Backup_Restore_MMU

//  ______________________________________________________________________
// 6.
// Setup MMU for Forth system (set MMU4-MMU6 to $28-$2A and MMU7 to $20)
                call    Set_forth_MMU

//  ______________________________________________________________________
// 5.
// Set current drive/directory, after step 6: the path is copied at $8000
// (page $28), not at $4000, the display of BASIC

//              ld      a, $00
//              rst     8
//              defb    $89     ; m_getsetdrv
//              rst     8
//              defb    $89     ; m_getsetdrv

                call    Set_Cur_Dir

//  ______________________________________________________________________
// 7.
// Get current handle via M_GETHANDLE and load ram: the heap pages and,
// in a standalone written by lib/ZAP.f, dictionary and user area
                call    Load_Segments

//  ______________________________________________________________________ 
// 8.
// set LAYER 1,2
                exx
                ld      bc, $0102
                call    Set_Layer

//  ______________________________________________________________________ 
// 9.
// pre-set the four main 16-bit registers
                ld      sp, (S0_origin)         // Calculator Stack Pointer
                ld      de, (R0_origin)         // Return Stack Pointer
                ld      bc, Cold_Start          // Instruction Pointer
                ld      ix, Next_Ptr            // Inner Interpreter Pointer

                // unlimited scrolling: print chr$26;chr$0
                // ld      a, 26
                // rst     $10
                // xor     a
                // rst     $10

                ei

            //  push    ix
            //  pop     hl
            //  rst     $20
                next                


//  ______________________________________________________________________ 
// Routine
// set current directory  /tools/vForth
Set_Cur_Dir:
                ld      hl, Tools_vForth_Directory
                ld      de, $8000 // temporary: page $28, free at startup
                ld      bc, 17    // length of Tools_vForth_Directory
                ldir
                exx
                ld      hl, $8000
            //  ld      hl, Tools_vForth_Directory
                exx
                ld      de, $01B1
                ld      c, 7
                ld      a, 0
                rst     8
                db      $94     // carry flag set on success !
                                // but we don't care for now, in case
                                // later INIT-BLK will issue an error
                ret

//  ______________________________________________________________________ 
// Routine 
// set MMU7 to $20  
Set_forth_MMU:
        ////    nextreg $53, $28         ;   MMU3  = $6000 no !!
                nextreg $54, $28         ;   MMU4  = $8000
                nextreg $55, $29         ;   MMU5  = $A000
                nextreg $56, $2A         ;   MMU6  = $C000
                nextreg $57, $20         ;   MMU7  = $E000
                ret

//  ______________________________________________________________________ 
// Routine, safe backup
// INput: hl:$6000, de:$E000 for backup or viceversa for restore.
Backup_Restore_MMU:
                nextreg $52, $2B        ;   MMU2  = $4000 never modified
                ld      bc, $2000       ;   8k
                ldir
                ld      a, (Saved_MMU)  
                nextreg $52, a
                ret

//  ______________________________________________________________________ 
// Routine:
// reserve MMU pages 
// $20 - $27 Heap Space (8 pages)
// $28 - $2A Main memory
// $2B : backup of MMU3
Restore_Reserve_MMU:
                ld      l, $20      // first page 
                ld      h, 8+3+1    // 8 HEAP, 3 MAIN, 1 BACKUP
Reserve_MMU_Loop:                
                ld      a, l            // pass page through a
                exx
                 // parameters:
Deallocate_MMU:                 
                 ld      hl, $0002      // L=2:reserve E', =3:deallocate, H=0:normal 8k page
                 ld      e, a           // E' is bank-id
                exx
                push    hl

                ld      c, 07           // page 7 for M_P3DOS
                ld      a, 1
                ld      de, $01BD  // IDE_BANK
                rst     8
                db      $94     // M_P3DOS

                pop     hl
                inc     l       // next page number
                dec     h       // decrease counter.
                jr      nz, Reserve_MMU_Loop
                ret

//  ______________________________________________________________________ 
// Routine 
// Input:  bc=$243B, a=reg, hl=array
// Operation: set  hardware register  a  to value at  (hl)
// Output: bc=$243B, a=a+1, hl=hl+1 
Put_MMU_status:
                ld      d, (hl)
                out     (c), a             
                inc     b        // 253Bh
                out     (c), d
                dec     b        // 243Bh
                inc     hl
                inc     a
                ret

//  ______________________________________________________________________ 
// Routine 
// Input:  bc=$243B, a=reg, hl=array
// Operation: get current value of hardware register  a  and store at (hl)
// Output: bc=$243B, a=a+1, hl=hl+1 
Get_MMU_status:
//              out     (c), a             
//              inc     b        // 253Bh
//              in      d ,(c)               
//              dec     b        // 243Bh
                call    NEXTREG_read
                ld      (hl), a
                inc     hl
                ret

//  ______________________________________________________________________ 
//
// basic        --
                New_Def BASIC, "BASIC", is_code, is_normal

// using dot-command, no more needs to return bc
//              pop     bc                      // return  TOS  value to Basic

                di

                ld      sp, $4000 - 4           // Carefully balanced from startup

                // address 
                ld      hl, Saved_Speed
                ld      bc , $243B

                // set speed
                ld      a, $07
                call    Put_MMU_status          

          //    inc     hl
          //    inc     hl
                // set MMU pages
                ld      a, $52
                ld      e, 6
MMU_put_loop:                
                call    Put_MMU_status
                dec     e
                jr      nz, MMU_put_loop
//  ______________________________________________________________________ 
                // restore layer ide mode
                ld      a, (hl)

                // decode what service $01D5 returned at startup
                // bits 0..1=layer (0,1,2)
                // bits 2..3=sub-mode for layer 1 (0=lores,1=ula,2=hires,3=hicol)
                exx
                ld      b, a
                rrca
                rrca
                and     3
                ld      c, a
                ld      a, b
                and     3
                ld      b, a
                call    Set_Layer

//  ______________________________________________________________________ 
//              Restore page from backup
                ld      hl, $4000
                ld      de, $6000
                call    Backup_Restore_MMU
//  ______________________________________________________________________ 
// 
                // free 8k pages    
                ld      a, 3
                ld      (Deallocate_MMU+1), a
                call    Restore_Reserve_MMU     // multiple IDE_BANK  !
//  ______________________________________________________________________ 

                // restore basic pointers
                ld      hl, (Saved_Basic_Add)   // restore h'l'
                exx
                ld      sp, (SP_Basic)          // restore Basic's SP
                
                ei

                // these two bytes are patched by BLK-INIT with RST8+$FF
Exit_with_error:
                xor     a
                halt
                ret                             // to where USR Basic was left

//  ______________________________________________________________________ 
//
// +-           n1 n2 -- n3
// leaves n1 with the sign of n2 as n3.
                Colon_Def PLUS_MINUS, "+-", is_normal
                dw      ZLESS                   // 0<
                                                // if
                dw      ZBRANCH
                dw      Plus_Minus_Endif - $
                dw          MINUS               //      minus
Plus_Minus_Endif:                               // endif 
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// d+-          d1 n -- d2
// leaves d1 with the sign of n as d2.
                Colon_Def DPLUS_MINUS, "D+-", is_normal
                dw      ZLESS                   // 0<
                                                // if
                dw      ZBRANCH
                dw      DPlus_Minus_Endif - $
                dw          DMINUS              //      dminus
DPlus_Minus_Endif:                              // endif 
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// abs          n1 -- n2
                Colon_Def ABS_OP, "ABS", is_normal
                dw      DUP                     // dup
                dw      PLUS_MINUS              // +-
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// dabs         d1 -- d2
                Colon_Def DABS, "DABS", is_normal
                dw      DUP                     // dup
                dw      DPLUS_MINUS             // d+-
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// m*           n1 n2 -- d
// multiply two integer giving a double
                Colon_Def MMUL, "M*", is_normal
                dw      TWO_DUP, XOR_OP, TO_R   // 2dup xor >r
                dw      ABS_OP, SWAP            // abs swap
                dw      ABS_OP, UM_MUL          // abs um*
                dw      R_TO, DPLUS_MINUS       // r> d+-
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// sm/rem       d n -- q r
// Symmetric division: divides a double into n giving quotient q and remainder r 
// the remainder has the sign of d.
                Colon_Def SMDIVM, "SM/REM", is_normal
                dw      OVER, TO_R, TO_R        // over >r >r
                dw      DABS, R_OP, ABS_OP      // dabs r abs 
                dw      UMDIVMOD                // um/mod
                dw      R_TO                    // r>
                dw      R_OP, XOR_OP            // r xor 
                dw      PLUS_MINUS, SWAP        // +- swap
                dw      R_TO                    // r>
                dw      PLUS_MINUS, SWAP        // +- swap
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// fm/mod       d n -- q r
// Floored division: divides a double into n giving quotient q and remainder r 
// the remainder has the sign of d.
                Colon_Def FMDIVM, "FM/MOD", is_normal
                dw      DUP, TO_R               // dup >r
                dw      SMDIVM
                dw      OVER, DUP
                dw      ZEQUAL, ZEQUAL
                dw      SWAP, ZLESS
                dw      R_OP, ZLESS
                dw      XOR_OP, AND_OP
                dw      ZBRANCH
                dw      Fm_Mod_Else - $
                dw          ONE_SUBTRACT
                dw          SWAP, R_TO
                dw          PLUS, SWAP
                dw      BRANCH
                dw      Fm_Mod_Endif - $
Fm_Mod_Else:
                dw          R_TO, DROP
Fm_Mod_Endif:
                dw      EXIT
//              dw      TWO_DUP                 // 2dup
//              dw      XOR_OP, TO_R, TO_R      // xor >r >r
//              dw      DABS, R_OP, ABS_OP      // dabs r abs 
//              dw      UMDIVMOD                // um/mod
//              dw      SWAP                    // swap
//              dw      II, ZLESS               // i'
//              dw      ONE, AND_OP, PLUS       // 0< 1 and +
//              dw      R_TO                    // r>
//              dw      PLUS_MINUS, SWAP        // +- swap
//              dw      R_OP                    // r@
//              dw      ZLESS                   // i'
//              dw      ONE, AND_OP, PLUS       // 0< 1 and +
//              dw      R_TO                    // r>
//              dw      PLUS_MINUS              // +- swap
//              dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// m/mod        d n -- q r
// multiply two integer giving a double
                Colon_Def MDIVM, "M/MOD", is_normal
                dw      SMDIVM
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// m/           d n -- q
// multiply two integer giving a double
                Colon_Def MDIV, "M/", is_normal
                dw      MDIVM, NIP
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// *            n1 n2 -- n3
// multiply two integer
                Colon_Def MUL, "*", is_normal
                dw      MMUL, DROP              // m* drop
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// /mod         n1 n2 -- n3 n4
// leaves quotient n4 and remainder n3 of the integer division n1 / n2. 
// The remainder has the sign of n1
                Colon_Def DIVMOD, "/MOD", is_normal
                dw      TO_R, S_TO_D, R_TO      // >r s->d r>
                dw      MDIVM                   // m/mod
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// /            n1 n2 -- n3
// division
                Colon_Def DIV, "/", is_normal
                dw      DIVMOD, NIP             // /mod nip
                dw      EXIT                    // ;
   
//  ______________________________________________________________________ 
//
// mod          n1 n2 -- n3
                Colon_Def MOD, "MOD", is_normal
                dw      DIVMOD, DROP            // /mod drop
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// */mod        n1 n2 n3 -- n4 n5
// leaves the quotient n5 and the remainder n4 of the operation
// (n1 * n2) / n3. The intermediate passage through a double number
// avoids loss of precision
                Colon_Def MUL_DIV_MOD, "*/MOD", is_normal
                dw      TO_R, MMUL              // >r  m*
                dw      R_TO, MDIVM             // r>  m/mod
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// */          n1 n2 n3 -- n4
// (n1 * n2) / n3. The intermediate passage through a double number avoids loss of precision
                Colon_Def MUL_DIV, "*/", is_normal
                dw     MUL_DIV_MOD              // */mod 
                dw     NIP                      // nip
                dw     EXIT                     // ;


//  ______________________________________________________________________ 
//
// m/mod        ud1 u2 -- u3 ud4
// mixed operation: it leaves the remainder u3 and the quotient ud4 of ud1 / u1.
// All terms are unsigned.
//              Colon_Def MDIV_MOD, "M/MOD", is_normal
//              dw      TO_R                    // >r           ( ud1 )
//              dw      ZERO, R_OP, UMDIVMOD    // 0 r um/mod   ( l rem1 h/r )            
//              dw      R_TO, SWAP, TO_R        // r> swap >r   ( l rem )
//              dw      UMDIVMOD                // um/mod       ( rem2 l/r )
//              dw      R_TO                    // r>           ( rem2 l/r h/r )
//              dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// (line)       n1 n2 -- a b
// sends the line n1 of block n2 to the disk buffer.
// it returns the address a and ca counter b = C/L meaning a whole line.
                Colon_Def CLINE, "(LINE)", is_normal
                dw      TO_R                    // >r
                dw      CL                      // c/l
                dw      BBUF, MUL_DIV_MOD       // */mod
                dw      R_TO                    // r>
                dw      BSCR, MUL, PLUS         // b/scr * +
                dw      BLOCK                   // block   ( forward )
                dw      PLUS                    // +
                dw      CL                      // c/l
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// .line        n1 n2 --
// Sends to output line  n1  of screen n2.
                Colon_Def DOT_LINE, ".LINE", is_normal
                dw      CLINE, LTRAILING, TYPE  // (line) -trailing type 
                dw      EXIT                    // ;

//  ______________________________________________________________________ 
//
// message       n1 n2 --
// prints error message to current channel.
// if WARNING is 0, prints "MSG#n".
// if WARNING is 1, prints line n of screen 4.
// if WARNING is -1, see ERROR
// value can be negative or beyond block 4.
                Colon_Def MESSAGE, "MESSAGE", is_normal
                dw      WARNING, FETCH          // warning @
                                                // if
                dw      ZBRANCH
                dw      Message_Else - $
                dw          LIT, 32, PLUS       //      32 +
                dw          TWO                 //      2
                dw          DOT_LINE            //      .line
                dw          SPACE               //      space
                                                // else

                dw      BRANCH
                dw      Message_ENdif - $
Message_Else:
                dw          C_DOT_QUOTE         //      .( msg#)    
                db          4, "msg#"                
                dw          DOT                 //      .  ( forward )
Message_ENdif:                                  // endif                
                dw      EXIT                    // ;


//  ______________________________________________________________________ 
//
// device
                Variable_Def DEVICE,   "DEVICE",   2

//  ______________________________________________________________________ 
