/* %XPT2LOC (D-038) after a chunk of the program that the reading cannot
   vouch for is refused, though the call is the first text of the next
   chunk: the chunk's data lines end at a line with text after its
   semicolon, which the interpreter does not read (what SAS reads is not
   confirmed by a source). The chunker
   cuts the program at the RUN; after the %LET line, where the macro
   processor runs no step, so the chunk reaches the interpreter whole.
   The transport file (ALPHA, x=1, made-up data) is made here, so a call
   that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
data _null_; input x; put "read " x; datalines;
1
; title 't'
%let z=1;
run;
%xpt2loc(filespec=tf)
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
