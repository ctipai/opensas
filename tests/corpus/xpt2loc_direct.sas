%xpt2loc(filespec='tests/corpus/includes/xpt_v5_two_members.xpt')
/* %XPT2LOC (D-038) runs in one form only: the first text of a line in the
   program's open code, with no macro quoting function run before it, where
   the text before it ends where a statement starts. Above, the first line
   of the program; below, each call reads both members of a made-up version
   5 file (ALPHA: id a01 and a02; BETA) after a different text. Where the
   text before the call is an unfinished step that writes ALPHA, that text
   runs first and the call then replaces ALPHA, so ALPHA holds the file's
   values. Every other form is refused: the xpt2loc_gap_*.sas fixtures.
   expect-rc: 0 */
filename tf "tests/corpus/includes/xpt_v5_two_members.xpt";
%macro chk(tag);
data _null_; put "&tag: alpha=%sysfunc(exist(work.alpha)) beta=%sysfunc(exist(work.beta))"; run;
proc datasets lib=work kill nolist; quit;
%mend;
%macro first(tag);
data _null_; set alpha(obs=1); put "&tag: " id=; run;
%mend;
%chk(first statement)
data _null_; x=1; run;
%xpt2loc(filespec=tf)
%chk(after a step)
title 'one';
%xpt2loc(filespec=tf)
title;
%chk(after a semicolon)
data alpha; id='zzz';
%xpt2loc(filespec=tf)
%first(text before the call ran first)
%chk(unfinished step before)
   %xpt2loc(filespec=tf)
%chk(after blanks)
	%xpt2loc(filespec=tf)
%chk(after a tab)
%xpt2loc(
  filespec=tf,
  memlist=alpha beta
)
%chk(split over lines)
%xpt2loc(filespec=tf, memlist=alpha)
%xpt2loc(filespec=tf, memlist=beta)
%chk(two calls in a row)
%let mem=beta;
%xpt2loc(filespec=tf, memlist=alpha &mem)
%chk(after a let)
%include "tests/corpus/includes/xpt2loc_plain_inc.sas";
%xpt2loc(filespec=tf)
title;
%chk(after an include)
title 'a"b;';
%xpt2loc(filespec=tf)
title "a""b;";
%xpt2loc(filespec=tf)
title 'it''s;';
%xpt2loc(filespec=tf)
title;
%chk(after literals holding quotes and semicolons)
title 'x'; /* don't; */
%xpt2loc(filespec=tf)
title;
%chk(after a comment holding a quote)
* a comment;
%xpt2loc(filespec=tf)
%chk(after a comment statement)
data alpha; input id $; datalines;
q
;
%xpt2loc(filespec=tf)
%first(after datalines)
%chk(after datalines)
data alpha; input id $; cards;
q
;
%xpt2loc(filespec=tf)
%first(after cards)
%chk(after cards)
data alpha; input id $; lines;
q
;
%xpt2loc(filespec=tf)
%first(after lines)
%chk(after lines)
data alpha; input id $; cards4;
r;s
 ;r;;;;
  ;;;;
%xpt2loc(filespec=tf)
%first(after cards4 holding semicolons)
%chk(after cards4)
data alpha; input id $; datalines4;
r;
;;;;
%xpt2loc(filespec=tf)
%first(after datalines4)
%chk(after datalines4)
