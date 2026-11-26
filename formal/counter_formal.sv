`timescale 1ns/1ps

// counter_formal: propriedades do counter para a verificação formal
// (`make formal counter`), ligadas a ele com `bind`.
//
// É o modelo para os outros módulos (formal/<módulo>_formal.sv). A diferença
// para o sva/counter_sva.sv é quem lê o arquivo:
//
//   - sva/ é lido pelo Verilator, na simulação. Ele confere as assertions só
//     nos estímulos que o testbench gerou.
//   - formal/ é lido pelo Yosys (read_slang) e provado pelo SymbiYosys. As
//     entradas do módulo ficam livres: o solver procura QUALQUER sequência de
//     entradas que viole uma assertion. Se não acha, a propriedade vale sempre.
//
// O read_slang só aceita uma parte da SVA, por isso o estilo é outro:
//
//   aceita:     assert/assume/cover imediatos dentro de always_ff ou
//               always_comb, com $past, $stable, $rose e $fell;
//               assert property (@(posedge clk) <expressão booleana>);
//               valor inicial em declaração (logic x = 1'b0).
//   não aceita: |->, |=>, ##N, disable iff, `else $error`, initial assume.
//
// Os mesmos três fatos do counter_sva.sv, escritos assim:
//   `a |=> b`  vira  `if ($past(a)) assert (b);` num always_ff.
//
// Este arquivo fica fora da simulação e do lint do Verilator: um assume é uma
// hipótese para o solver, e no Verilator ele viraria um assert que reprova
// testbenches que não começam em reset.

module counter_formal #(
    parameter int WIDTH = 8
) (
    input logic             clk,
    input logic             rst,
    input logic             en,
    input logic [WIDTH-1:0] q
);

    // $past(x) no primeiro ciclo não tem passado: o solver escolheria
    // qualquer valor, e uma assertion falharia por um "antes" que nunca
    // existiu. past_ok fica 0 no primeiro ciclo e 1 depois, e as assertions
    // só valem com ele em 1.
    //
    // O valor inicial (= 1'b0) é o que o solver usa no ciclo 0. No rtl/ isso
    // seria proibido (um ASIC não tem valor de power-up), mas aqui não é
    // hardware: é só um marcador para a prova.
    logic past_ok = 1'b0;

    always_ff @(posedge clk) begin
        past_ok <= 1'b1;
    end

    // assume: uma hipótese, não uma verificação. O solver só considera
    // sequências em que ela vale. Aqui: o circuito começa em reset, como na
    // placa. Sem isso, o ciclo 0 teria um q qualquer.
    always_comb begin
        if (!past_ok) begin
            assume (rst);
        end
    end

    always_ff @(posedge clk) begin
        if (past_ok) begin
            // Depois de uma borda com rst = 1, q vale zero.
            if ($past(rst)) begin
                reset_zera: assert (q == '0);

            // Com en = 1, q soma um (e volta a zero depois do máximo).
            end else if ($past(en)) begin
                en_soma: assert (q == WIDTH'($past(q) + 1'b1));

            // Com en = 0, q não muda.
            end else begin
                sem_en_segura: assert (q == $past(q));
            end

            // cover: o contrário de um assert. O solver tem que ACHAR uma
            // sequência de entradas que chegue aqui. Confere que as
            // assertions acima não passam só porque o estado nunca é
            // alcançado (uma assertion sobre um estado impossível sempre
            // passa). Com WIDTH = 8, q chega ao máximo em 256 ciclos, além
            // do DEPTH padrão (20); por isso o cover usa um valor menor.
            chega_a_10: cover (q == WIDTH'(10));
        end
    end

endmodule

// Põe um counter_formal (instância u_formal) dentro do counter, como o bind
// do sva/counter_sva.sv.
bind counter counter_formal #(.WIDTH(WIDTH)) u_formal (.*);
