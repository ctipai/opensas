/* %XPT2LOC (D-038) in a %DO %UNTIL condition (the body runs once first, as %UNTIL tests at the end) is a gap (exit 2): SAS's macro
   generates whole DATA steps, which this call does not make there. The run
   ends at the call: nothing after it is expanded or run, and neither is the
   step it stands in. The transport file is made here, so a call that ran
   would make WORK.PAIR. Made-up data.
   expect-rc: 2 */
data pair; id='a01'; run;
libname out xport "pair.xpt";
proc copy in=work out=out; select pair; run;
proc datasets lib=work kill nolist; quit;
data _null_; put "before"; run;
%macro c; %do %until(%xpt2loc(filespec='pair.xpt')1); %put in; %end; %mend; %c
%put after;
data _null_; put "pair=%sysfunc(exist(work.pair))"; run;
