/* %XPT2LOC (D-038) after a byte the macro layer uses to mark a quoted star
   (0x07) written in the program itself: the interpreter reads a comment
   opener (slash, star) there, so the call is inside a comment; any such byte
   in the text makes the reading unsure. The run ends at the call: nothing
   after it runs. The transport file (ALPHA, x=1, made-up data) is made here,
   so a call that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
/ ;
%xpt2loc(filespec=tf)
*/
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
