module trace_dump;
    initial begin
        $dumpfile(`DUMPFILE);
        $dumpvars;
    end
endmodule

bind `TOPNAME trace_dump u_trace_dump();
