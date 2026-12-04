/* %XPT2LOC (D-038) errors, each an ERROR and no data set (made-up names):
   a missing file and an unassigned fileref (SAS's INFILE messages "Physical
   file does not exist" and "No logical assign for filename"), an unassigned
   LIBREF= ("Libref ... is not assigned."), a parameter the macro does not
   declare and a positional one (the macro processor's messages), and no
   FILESPEC= (the macro has no default; the smallest ERROR, named).
   NOSYNTAXCHECK runs every step after the first ERROR.
   expect-rc: 1 */
options nosyntaxcheck;
%xpt2loc(filespec='tests/corpus/includes/no_such_transport.xpt')
%xpt2loc(filespec=nosuchfr)
%xpt2loc(libref=nolib, filespec='tests/corpus/includes/xpt_v5_pair.xpt')
%xpt2loc(filespec='tests/corpus/includes/xpt_v5_pair.xpt', format=v8)
%xpt2loc('tests/corpus/includes/xpt_v5_pair.xpt')
%xpt2loc()
data _null_; put "pair=%sysfunc(exist(work.pair))"; run;
