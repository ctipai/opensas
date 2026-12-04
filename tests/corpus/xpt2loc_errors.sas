/* %XPT2LOC (D-038) errors, each an ERROR and no data set (made-up names):
   a missing file, an unassigned fileref, an unassigned LIBREF=, a parameter
   the macro does not declare, a keyword given twice, a MEMLIST= name
   holding an odd run of double quotes (a syntax error in the macro's
   $MEMWANT step, where an even run is a doubled quote), no
   FILESPEC= (the macro has no default), and a positional parameter ("More
   positional parameters found than defined.", the macro processor's message
   SAS users quote). No SAS page found shows the others' messages, so each is
   the smallest ERROR that names its cause.
   The transport file is made here, so a call that ran would make
   WORK.PAIR. NOSYNTAXCHECK runs every step after the first ERROR.
   expect-rc: 1 */
options nosyntaxcheck;
data pair; id='a01'; run;
libname out xport "pair.xpt";
proc copy in=work out=out; select pair; run;
proc datasets lib=work kill nolist; quit;
%xpt2loc(filespec='tests/corpus/includes/no_such_transport.xpt')
%xpt2loc(filespec=nosuchfr)
%xpt2loc(libref=nolib, filespec='pair.xpt')
%xpt2loc(filespec='pair.xpt', format=v8)
%xpt2loc('pair.xpt')
%xpt2loc(filespec='pair.xpt', filespec='pair.xpt')
%xpt2loc(filespec='pair.xpt', memlist='a"""b')
%xpt2loc()
data _null_; put "pair=%sysfunc(exist(work.pair))"; run;
