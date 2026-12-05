/* %XPT2LOC (D-038) reached through %UNQUOTE of a macro parameter holding a %NRSTR call, inside an unfinished step is refused (exit 2). What SAS
   does there is not confirmed by a source; opensas runs %XPT2LOC only as the first
   text of a line in open code with no macro quoting before it, refuses it elsewhere and ends the run:
   nothing after it is expanded or run, the unfinished step (x=99) does not
   run, and no data set is read. The transport file (ALPHA, x=1, made-up
   data) is made here, so a call that ran would make WORK.ALPHA.
   expect-rc: 2 */
data alpha; x=1; run;
libname out xport "alpha.xpt";
proc copy in=work out=out; select alpha; run;
proc datasets lib=work kill nolist; quit;
filename tf "alpha.xpt";
data _null_; put "before"; run;
%macro p(c); data alpha; x=99; %unquote(&c) data _null_; set alpha; put x=; run; %mend; %p(%nrstr(%xpt2loc(filespec=tf)))
%put after;
data _null_; put "alpha=%sysfunc(exist(work.alpha))"; run;
