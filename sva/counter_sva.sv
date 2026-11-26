`timescale 1ns/1ps

// counter_sva: assertions do counter, ligadas a ele com `bind`.
//
// É o modelo para as assertions dos outros módulos (sva/<módulo>_sva.sv). Por
// que um módulo separado em vez de assertions dentro do RTL:
//
//   - o RTL fica limpo, sem `ifndef SYNTHESIS`;
//   - o `bind` no fim do arquivo instancia este módulo dentro de TODA
//     instância do counter, sem mudar uma linha do counter.sv;
//   - as assertions valem em qualquer testbench que use o counter, não só no
//     counter_tb.
//
// O Makefile compila sva/ só no Verilator (lint e testes). O Yosys nunca vê
// estes arquivos: assertions não viram hardware.
//
// As portas são todas entradas: este módulo só observa o counter. Os nomes
// são os mesmos do counter, para o `.*` do bind ligar tudo pelo nome.

module counter_sva #(
    parameter int WIDTH = 8
) (
    input logic             clk,
    input logic             rst,
    input logic             en,
    input logic [WIDTH-1:0] q
);

    // Uma assertion concorrente é avaliada a cada borda de clk. `a |=> b`
    // quer dizer "se a vale nesta borda, b tem que valer na próxima".
    // `disable iff (rst)` desliga a verificação durante o reset.
    //
    // Uma falha imprime a mensagem e para a simulação com código de saída
    // diferente de zero: o teste reprova, como um assert do testbench.

    // Depois de uma borda com rst = 1, q vale zero.
    reset_zera: assert property (@(posedge clk) rst |=> q == '0)
        else $error("q = %0d depois do reset, esperado 0", q);

    // Com en = 1, q soma um (e volta a zero depois do máximo: a soma é
    // feita em WIDTH bits, então o estouro some sozinho).
    en_soma: assert property (@(posedge clk) disable iff (rst)
        en |=> q == WIDTH'($past(q) + 1'b1))
        else $error("q = %0d com en = 1, esperado %0d", q, WIDTH'($past(q) + 1'b1));

    // Com en = 0, q não muda.
    sem_en_segura: assert property (@(posedge clk) disable iff (rst)
        !en |=> $stable(q))
        else $error("q mudou de %0d para %0d com en = 0", $past(q), q);

endmodule

// Põe um counter_sva (instância u_sva) dentro de cada counter. WIDTH vem do
// counter, então as assertions acompanham qualquer largura que o pai escolher.
bind counter counter_sva #(.WIDTH(WIDTH)) u_sva (.*);
