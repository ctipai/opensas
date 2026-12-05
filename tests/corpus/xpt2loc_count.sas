/* %XPT2LOC (D-038) counts a member's observations as SAS's published source
   of the macro does, which is not the XPORT engine's rule (made-up data):
   - the text-only member of xport_text_only_blank_records.sas (20 records
     of 10 bytes, the last 9 blank, 240 bytes of data): floor(240 / 10) = 24
     records, less the all-blank ones inside the last 80-byte record (17 to
     24): 16 (the engine reads 11);
   - a member with a numeric column whose second record is 0 and blank: the
     macro reads all 3 records (the engine ends the member there: 1).
   expect-rc: 0 */
libname e1 xport "tests/corpus/includes/xpt_v5_text_blank.xpt";
libname e2 xport "tests/corpus/includes/xpt_v5_num_zero_blank.xpt";
data _null_; set e1.txt nobs=n; if _n_ = 1 then put 'engine text-only ' n=; run;
data _null_; set e2.mixz nobs=n; if _n_ = 1 then put 'engine numeric ' n=; run;
%xpt2loc(filespec='tests/corpus/includes/xpt_v5_text_blank.xpt')
%xpt2loc(filespec='tests/corpus/includes/xpt_v5_num_zero_blank.xpt')
data _null_; set txt nobs=n; if _n_ = 1 then put 'xpt2loc text-only ' n=; run;
data _null_; set mixz; put 'xpt2loc numeric ' n= c=; run;
