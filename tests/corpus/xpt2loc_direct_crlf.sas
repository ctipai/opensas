/* %XPT2LOC (D-038) where a statement starts in a program whose lines end
   with a carriage return and a line feed: both are blanks, and data lines
   end at a line that starts with a semicolon before its CR. Each call reads
   both members of a made-up version 5 file (ALPHA: id a01 and a02; BETA).
   expect-rc: 0 */
filename tf "tests/corpus/includes/xpt_v5_two_members.xpt";
%macro chk(tag);
data _null_; put "&tag: alpha=%sysfunc(exist(work.alpha)) beta=%sysfunc(exist(work.beta))"; run;
proc datasets lib=work kill nolist; quit;
%mend;
%macro first(tag);
data _null_; set alpha(obs=1); put "&tag: " id=; run;
%mend;
data _null_; x=1; run;
%xpt2loc(filespec=tf)
%chk(after a step)
title 'a';
%xpt2loc(filespec=tf)
title;
%chk(after a semicolon)
data alpha; input id $; datalines;
q
;
%xpt2loc(filespec=tf)
%first(after datalines)
%chk(after datalines)
data alpha; input id $; cards4;
r;
;;;;
%xpt2loc(filespec=tf)
%first(after cards4)
%chk(after cards4)
