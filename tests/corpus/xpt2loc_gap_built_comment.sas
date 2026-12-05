/* %XPT2LOC (D-038) inside a block comment whose opener is built from a macro
   variable (`/&s` with s=*): the text handed to the interpreter is read, and
   it is inside the comment. The run ends at the call: nothing after it runs.
   The transport file (ALPHA, x=1, made-up data) is made here, so a call that
   ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
%let s=*;
/&s ;
%xpt2loc(filespec=tf)
*/
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
