#!/usr/bin/env bash
# Teste de um mutante para o `make mutation` (veja scripts/mutation.mcy).
#
# O MCY roda este script uma vez por mutante, dentro de
# build/<módulo>-mutation/tasks/<id>/. Ele:
#   1. gera mutated.v: o DUT já elaborado pelo Yosys (com os submódulos), com
#      a mutação descrita em input.txt (o create_mutated.sh vem com o MCY);
#   2. compila o testbench que já existe com mutated.v no lugar do RTL do DUT;
#   3. escreve o veredito em output.txt: PASS se o testbench passou (o mutante
#      escapou), FAIL se ele reprovou (o mutante foi pego).
#
# O Makefile também o roda uma vez sem mutação nenhuma (input.txt vazio), em
# tasks/baseline/: se o testbench não passa com o netlist original, a rodada
# não vale nada.
#
# O Makefile passa o resto pelo ambiente:
#   MUT_REPO      raiz do repositório (a simulação roda dali, como no make test,
#                 para os caminhos relativos do testbench valerem)
#   MUT_TOP       nome do módulo (o testbench é <módulo>_tb)
#   MUT_SRCS      o resto do RTL (sem o arquivo do DUT) e o _tb.sv
#   MUT_VERILATOR flags do Verilator (as do make test, com -j 1)
#   MUT_SIM_ARGS  seed e plusargs, os mesmos do make test
#   MUT_TIMEOUT   segundos até desistir da simulação
#
# O resto do RTL entra porque o testbench pode instanciar outros módulos além
# do DUT. Não há conflito de nomes: os submódulos do DUT saem do Yosys com
# nomes próprios (cpu_alu$cpu_core.alu).
#
# Um mutante pode prender o testbench num laço (um `wait` por um sinal que
# nunca sobe, com o clock ainda rodando). O timeout conta como FAIL: o
# testbench percebeu que algo está errado, só que demorando.
#
# Um erro de compilação do Verilator não é um veredito sobre o testbench nem um
# limite conhecido do Yosys: vira ERROR, e o MCY para a rodada inteira em vez
# de contar o mutante errado.

exec 2>&1
set -u

# Algumas mutações o próprio Yosys não consegue montar (um reset síncrono na
# porta de leitura assíncrona de uma memória, por exemplo: ele aborta num
# assert interno). Não é um veredito sobre o testbench: SKIP, e o mutante fica
# fora da conta (etiqueta INVALID).
if ! bash "$SCRIPTS/create_mutated.sh" -o mutated.v; then
    echo "1 SKIP" >output.txt
    exit 0
fi

# O Yosys escreve toda memória com o índice descendente (reg [7:0] mem
# [255:0]), mesmo que o RTL a declare ascendente (mem [0:255] ou mem [256], a
# convenção do SystemVerilog). O acesso por índice (mem[addr]) não muda, mas a
# cópia ou comparação do array inteiro é posicional: no testbench,
# `model.mem = dut.nram.mem` poria mem[255] em model.mem[0]. Por isso as
# memórias voltam a ser ascendentes. Um RTL com memória descendente e um
# testbench que copia o array inteiro reprovam no baseline do Makefile.
sed -i -E 's/^(\s*reg (\[[^]]*\] )?\S+ ?)\[([0-9]+):([0-9]+)\];$/\1[\4:\3];/' mutated.v

# O netlist do Yosys não tem `timescale. Se o testbench tem, o Verilator exige
# um para todos (TIMESCALEMOD); --timescale vale só para quem não declara.
# -Wno-fatal: o netlist gerado dispara avisos de estilo que não importam aqui.
# -Wno-PINNOTFOUND: o netlist já vem com os parâmetros do testbench aplicados
# (o Makefile elaborou o DUT com eles) e não declara mais `parameter`; o
# #(.WIDTH(4)) da instância vira uma ligação sem destino, que pode ser ignorada.
# shellcheck disable=SC2086 # as listas de flags e fontes são separadas por espaço
if ! verilator $MUT_VERILATOR -Wno-fatal -Wno-PINNOTFOUND --timescale 1ns/1ps \
        --top-module "${MUT_TOP}_tb" --Mdir obj -o sim \
        mutated.v $MUT_SRCS >build.log 2>&1; then
    cat build.log
    echo "1 ERROR" >output.txt
    exit 0
fi

sim=$PWD/obj/sim
# shellcheck disable=SC2086
(cd "$MUT_REPO" && timeout "$MUT_TIMEOUT" "$sim" $MUT_SIM_ARGS) >sim.log 2>&1
status=$?

# Mesmo critério do make test: código zero e uma linha só com PASS.
if [ "$status" = 0 ] && grep -qx PASS sim.log; then
    echo "1 PASS" >output.txt
else
    echo "1 FAIL" >output.txt
fi
