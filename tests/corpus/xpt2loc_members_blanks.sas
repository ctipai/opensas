/* %XPT2LOC (D-038): MEMLIST= with STR (macro function) blanks around one name reads that
   member alone, as the QSUBSTR macro function's quoted blank is a blank to the macro's %TRIM.
   The file (made-up data) is a version 5 library of ALPHA and BETA.
   expect-rc: 0 */
filename tf "tests/corpus/includes/xpt_v5_two_members.xpt";
%xpt2loc(memlist=%str(  alpha  ), filespec=tf)
data _null_; put "masked blanks around: alpha=%sysfunc(exist(work.alpha)) beta=%sysfunc(exist(work.beta))"; run;
