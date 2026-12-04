/* %XPT2LOC (D-038) with the parameters SAS's source of the macro declares:
   `%macro xpt2loc(libref=work,memlist=_all_,filespec=);`. The file (made-up
   data) is a version 5 library of two members, ALPHA (with a data set
   label) and BETA. MEMLIST= names members in any case or as a quoted name
   literal; _ALL_ (the default) is every member; a member the file lacks is
   no data set and no message, as in the macro. FILESPEC= is a quoted path or
   an unquoted fileref. LIBREF= is WORK by default or an assigned libref,
   emptied first so that a former run's data sets cannot pass the check.
   An empty MEMLIST= reads no member and says nothing: the macro's $MEMWANT
   step then writes only start=' ' (its implicit OUTPUT). A %STR blank is a
   blank, as %QSUBSTR's quoted blank is to the macro's %TRIM. A doubled
   double quote in a quoted name is one double quote in the string the macro
   writes (start=upcase(left("alpha""")), so ALPHA" is no member, and no
   error.
   expect-rc: 0 */
filename tf "tests/corpus/includes/xpt_v5_two_members.xpt";
%xpt2loc(memlist=Beta, filespec=tf)
data _null_; put "beta=%sysfunc(exist(work.beta)) alpha=%sysfunc(exist(work.alpha))"; run;
data _null_; set beta; put name=; run;
%xpt2loc(memlist='alpha'n nosuch, filespec="tests/corpus/includes/xpt_v5_two_members.xpt")
data _null_; put "alpha=%sysfunc(exist(work.alpha)) nosuch=%sysfunc(exist(work.nosuch))"; run;
proc contents data=alpha; run;
data _null_; set alpha; put id= x=; run;
proc datasets lib=work kill nolist; quit;
%xpt2loc(memlist=, filespec=tf)
data _null_; put "empty memlist: alpha=%sysfunc(exist(work.alpha)) beta=%sysfunc(exist(work.beta))"; run;
%xpt2loc(memlist=%str(alpha beta), filespec=tf)
data _null_; put "masked blank: alpha=%sysfunc(exist(work.alpha)) beta=%sysfunc(exist(work.beta))"; run;
proc datasets lib=work kill nolist; quit;
%xpt2loc(memlist=%str(  alpha  ), filespec=tf)
data _null_; put "masked blanks around: alpha=%sysfunc(exist(work.alpha)) beta=%sysfunc(exist(work.beta))"; run;
proc datasets lib=work kill nolist; quit;
%xpt2loc(memlist='alpha""' beta, filespec=tf)
data _null_; put "doubled quote: alpha=%sysfunc(exist(work.alpha)) beta=%sysfunc(exist(work.beta))"; run;
proc datasets lib=work kill nolist; quit;
libname keep ".zig-cache/xpt2loc_members";
proc datasets lib=keep kill nolist; quit;
data _null_; put "before: keep.alpha=%sysfunc(exist(keep.alpha)) keep.beta=%sysfunc(exist(keep.beta))"; run;
%xpt2loc(libref=keep, filespec='tests/corpus/includes/xpt_v5_two_members.xpt')
data _null_; put "into keep: work.alpha=%sysfunc(exist(work.alpha)) work.beta=%sysfunc(exist(work.beta))"; run;
data _null_; set keep.alpha keep.beta; put id= name=; run;
