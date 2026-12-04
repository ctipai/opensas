/* %XPT2LOC (D-038) runs between statements: SAS's macro generates whole
   DATA steps there. A call inside a statement, or one CALL EXECUTE queues,
   is a gap (exit 2): no data set is made. So is a call inside a macro
   statement (%LET, %PUT, a %IF condition), where SAS would put the
   generated DATA steps into the statement's text. Made-up data.
   expect-rc: 2 */
options nosyntaxcheck;
data _null_;
  x = %xpt2loc(filespec='tests/corpus/includes/xpt_v5_pair.xpt') 1;
run;
data _null_;
  call execute("%nrstr(%xpt2loc(filespec='tests/corpus/includes/xpt_v5_pair.xpt'))");
run;
%let x=%xpt2loc(filespec='tests/corpus/includes/xpt_v5_pair.xpt');
%put %xpt2loc(filespec='tests/corpus/includes/xpt_v5_pair.xpt');
%macro c; %if %xpt2loc(filespec='tests/corpus/includes/xpt_v5_pair.xpt')= %then %put empty; %mend; %c
data _null_; put "pair=%sysfunc(exist(work.pair))"; run;
