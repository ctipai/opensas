/* D-037: a whole extra block of 80 blanks after a member's data cannot be
   told from blank records. A member with a numeric column ends at its first
   all-blank record, so its 2 records read as 2 with 160 extra blanks. A
   text-only member of 2 records of 10 bytes with 80 extra blanks has a
   160-byte section, which must hold at least 9 records: it reads 9, the last
   7 blank. This pins that known limit; it is not a feature. Made-up data.
   expect-rc: 0 */
libname n xport "tests/corpus/includes/xpt_num_b160.xpt";
libname t xport "tests/corpus/includes/xpt_text_b80.xpt";
data _null_; set n.m nobs=k; if _n_ = 1 then put 'numeric ' k=; run;
data _null_; set t.txt nobs=k; if _n_ = 1 then put 'text-only ' k=; run;
