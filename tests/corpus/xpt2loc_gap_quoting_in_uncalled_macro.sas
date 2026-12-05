/* %XPT2LOC (D-038) after a quoting function in a macro that is defined and
   not called (what SAS does with it there is not confirmed by a source). The
   run ends at the call: nothing after it runs. The transport file (ALPHA,
   x=1, made-up data) is made here, so a call that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
%macro q; %let v=%bquote(a); %mend;
%xpt2loc(filespec=tf)
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
