/* %XPT2LOC (D-038) errors, each an ERROR and no data set (made-up names):
   a missing file, an unassigned fileref, an unassigned LIBREF=, a parameter
   the macro does not declare, a keyword given twice, a MEMLIST= name
   holding a double quote (a syntax error in the macro's $MEMWANT step), no
   FILESPEC= (the macro has no default), and a positional parameter ("More
   positional parameters found than defined.", the macro processor's message
   SAS users quote). No SAS page found shows the others' messages, so each is
   the smallest ERROR that names its cause.
   NOSYNTAXCHECK runs every step after the first ERROR.
   expect-rc: 1 */
options nosyntaxcheck;
%xpt2loc(filespec='tests/corpus/includes/no_such_transport.xpt')
%xpt2loc(filespec=nosuchfr)
%xpt2loc(libref=nolib, filespec='tests/corpus/includes/xpt_v5_pair.xpt')
%xpt2loc(filespec='tests/corpus/includes/xpt_v5_pair.xpt', format=v8)
%xpt2loc('tests/corpus/includes/xpt_v5_pair.xpt')
%xpt2loc(filespec='tests/corpus/includes/xpt_v5_pair.xpt', filespec='tests/corpus/includes/xpt_v5_pair.xpt')
%xpt2loc(filespec='tests/corpus/includes/xpt_v5_pair.xpt', memlist='a"b')
%xpt2loc()
data _null_; put "pair=%sysfunc(exist(work.pair))"; run;
