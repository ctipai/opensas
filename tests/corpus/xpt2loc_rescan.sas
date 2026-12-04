/* %XPT2LOC (D-038) runs where a statement starts in open code or in a
   macro's text, and a quoting function's or %UNQUOTE's re-scan is part of
   that text: the call's text ends where the call stands. Each form below
   reads both members of a made-up version 5 file (ALPHA and BETA).
   expect-rc: 0 */
filename tf "tests/corpus/includes/xpt_v5_two_members.xpt";
%macro chk(tag);
data _null_; put "&tag: alpha=%sysfunc(exist(work.alpha)) beta=%sysfunc(exist(work.beta))"; run;
proc datasets lib=work kill nolist; quit;
%mend;
%chk(none yet)
%macro m(a=); %unquote(&a) %mend;
%m(a=%nrstr(%xpt2loc(filespec=tf)))
%chk(a parameter unquoted in the macro)
%macro m2; %let x=%nrstr(%xpt2loc(filespec=tf)); %unquote(&x) %mend;
%m2
%chk(a let value unquoted in the macro)
%str(%xpt2loc(filespec=tf))
%chk(open code in str)
%unquote(%xpt2loc(filespec=tf))
%chk(open code in unquote)
%macro m3; %if 1 %then %xpt2loc(filespec=tf); %mend;
%m3
%chk(a then branch)
data _null_; x=1; run; %str( %xpt2loc(filespec=tf) )
%chk(str after a step)
