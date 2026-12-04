/* XPORT version 8 read, through %XPT2LOC (D-038): the XPORT engine reads
   version 5 only, so the version 8 file is read with the macro and the
   version 5 file with the engine. includes/xpt_v8_pair.xpt and
   includes/xpt_v5_pair.xpt hold the same 3-row table, written by an
   independent implementation (ReadStat, through pyreadstat 1.3.8
   write_xport with file_format_version 8 and 5). The v8 copy has a 16-char
   name (LONGVARIABLENAME), its 56-char label (from the LABELV8 section), a
   230-byte char variable, numeric missings and a data set label. The v5
   copy has the same data under the 8-char name LONGVARI and the label cut
   to 40. Both are printed (contents, then every value), then PROC COMPARE
   on the values after the rename. */
%xpt2loc(libref=work, memlist=pair, filespec='tests/corpus/includes/xpt_v8_pair.xpt')
libname v5 xport "tests/corpus/includes/xpt_v5_pair.xpt";
data a8; set pair; run;
data a5; set v5.pair; run;
proc contents data=pair; run;
proc contents data=v5.pair; run;
data _null_;
  set a8;
  n = length(note);
  put usubjid= longvariablename= age= n=;
run;
data _null_;
  set a5;
  n = length(note);
  put usubjid= longvari= age= n=;
run;
data b5; set a5; rename longvari=longvariablename; run;
proc compare base=b5 compare=a8;
run;
