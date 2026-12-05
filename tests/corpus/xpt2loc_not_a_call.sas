/* %XPT2LOC (D-038) written inside a single-quoted literal, a block comment
   or a %* macro comment is no call, in SAS as in opensas: the macro
   processor does not read macro calls there. Nothing is read and the run
   goes on. The file is a made-up version 5 library (ALPHA, BETA).
   expect-rc: 0 */
data _null_; put '%xpt2loc(filespec="tests/corpus/includes/xpt_v5_two_members.xpt")'; run;
/*
%xpt2loc(filespec='tests/corpus/includes/xpt_v5_two_members.xpt')
*/
%* %xpt2loc(filespec='tests/corpus/includes/xpt_v5_two_members.xpt');
data _null_; put "alpha=%sysfunc(exist(work.alpha)) beta=%sysfunc(exist(work.beta))"; run;
