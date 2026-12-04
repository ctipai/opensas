%xpt2loc(filespec='tests/corpus/includes/xpt_v5_two_members.xpt')
/* %XPT2LOC (D-038) runs where it is written directly where a statement
   starts, in open code or in a macro's text: the first statement above, and
   each form below. Each reads both members of a made-up version 5 file
   (ALPHA: id a01 and a02; BETA). Where text before the call is an unfinished
   step that writes ALPHA, that text runs first and the call then replaces
   ALPHA, so ALPHA holds the file's values. A `;` inside a quoted literal
   (either quote, doubled quotes), a comment or DATALINES ends no statement,
   but a statement after them starts one.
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
data _null_; x=1; run; %xpt2loc(filespec=tf)
%chk(after a step)
title 'one'; %xpt2loc(filespec=tf)
title;
%chk(after a semicolon)
data alpha; id='zzz'; %xpt2loc(filespec=tf)
%first(text before the call ran first)
%chk(unfinished step before)
%macro m1; %xpt2loc(filespec=tf) %mend;
%m1
%chk(in a macro)
%macro m3; data alpha; id='zzz'; %xpt2loc(filespec=tf) %mend;
%macro m2; %m3 %mend;
%macro mm; %m2 %mend;
%mm
%first(three deep with a step before)
%chk(three deep)
%macro t(a); %if &a=1 %then %xpt2loc(filespec=tf); %else %xpt2loc(filespec=tf, memlist=beta); %mend;
%t(1)
%chk(then)
%t(2)
%chk(else)
%macro td(a); %if &a=1 %then %do; data alpha; id='zzz'; %xpt2loc(filespec=tf) %end; %else %do; %xpt2loc(filespec=tf, memlist=alpha) %end; %mend;
%td(1)
%first(then do with a step before)
%chk(then do)
%td(2)
%chk(else do)
%macro loop; %do i=1 %to 2; %xpt2loc(filespec=tf, memlist=%scan(alpha beta, &i)) %end; %mend;
%loop
%chk(do loop)
%include "tests/corpus/includes/xpt2loc_direct_inc.sas";
%chk(include)
%xpt2loc(
  filespec=tf,
  memlist=alpha beta
)
%chk(split over lines)
%xpt2loc(filespec=tf, memlist=alpha) %xpt2loc(filespec=tf, memlist=beta)
%chk(two calls in a row)
title 'a"b;'; %xpt2loc(filespec=tf)
title;
%chk(a double quote inside single quotes)
title "a""b;"; %xpt2loc(filespec=tf)
title;
%chk(doubled double quotes)
title 'it''s;'; %xpt2loc(filespec=tf)
title;
%chk(doubled single quotes)
title 'x'; /* don't; */ %xpt2loc(filespec=tf)
title;
%chk(a quote inside a comment)
* a comment; %xpt2loc(filespec=tf)
%chk(after a comment statement)
data alpha; input id $; datalines;
"q
;
%xpt2loc(filespec=tf)
%first(after datalines holding a double quote)
%chk(after datalines)
data alpha; input id $; cards4;
"r
;;;;
%xpt2loc(filespec=tf)
%first(after cards4 holding a double quote)
%chk(after cards4)
