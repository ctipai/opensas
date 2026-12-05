/* %XPT2LOC (D-038) runs after macro quoting that is written in the program
   but never runs: in a block comment, in a single-quoted literal and in a
   macro that is defined and not called. The rule refuses a call after a
   quoting function has run, which these do not. The file is a made-up
   version 5 library (ALPHA, BETA).
   expect-rc: 0 */
/* %str(;) */
title '%nrstr(x)';
%macro q; %let v=%bquote(a); %mend;
%xpt2loc(filespec='tests/corpus/includes/xpt_v5_two_members.xpt')
title;
data _null_; put "alpha=%sysfunc(exist(work.alpha)) beta=%sysfunc(exist(work.beta))"; run;
