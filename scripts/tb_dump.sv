// tb_dump: grava as ondas de qualquer testbench, para nenhum precisar repetir
// o bloco de $dumpfile/$dumpvars.
//
// O Makefile compila este arquivo junto com o testbench nos builds com trace
// (make waves e make debug; o make test não grava ondas) e define TB_TOP com o nome do módulo do testbench (-DTB_TOP=counter_tb). O
// `bind` no fim põe uma instância de tb_dump dentro do testbench, como o
// Makefile já faz com as assertions de sva/.
//
// O nome do arquivo vem pelo plusarg +dumpfile=<arquivo>, que o Makefile passa
// ao simulador. Sem ele, nada é gravado. $dumpvars sem argumentos grava a
// hierarquia toda: o testbench, o DUT e tudo abaixo dele.
//
// Fica em scripts/, fora de tb/, porque não é um testbench e o Makefile só
// precisa dele quando há trace.

module tb_dump;
    initial begin
        string dump_file;
        if ($value$plusargs("dumpfile=%s", dump_file) != 0) begin
            $dumpfile(dump_file);
            $dumpvars;
        end
    end
endmodule

bind `TB_TOP tb_dump u_tb_dump();
