#!/usr/bin/env bash
# Teste de equivalência de um mutante para o `make mutation` (veja
# scripts/mutation.mcy). O MCY só o roda para os mutantes que o testbench
# deixou passar, dentro de build/<módulo>-mutation/tasks/<id>/.
#
# A pergunta é: alguma entrada faz alguma saída do mutante diferir da do
# original? Se não, o mutante é equivalente (mudar aquele bit não muda nada
# que se possa observar), e nenhum testbench conseguiria pegá-lo. Ele sai da
# lista dos que escaparam.
#
# Como: o SymbiYosys monta um miter, o original (gold) e o mutante (gate) lado
# a lado, com as mesmas entradas, e procura por BMC, em até MUT_DEPTH ciclos,
# uma sequência de entradas em que alguma saída difere.
#   PASS: não achou; o mutante é equivalente (dentro de MUT_DEPTH ciclos).
#   FAIL: achou; o testbench tem uma lacuna de verdade.
#
# Os dois começam com todos os registradores em zero (setundef -init), para
# só a mutação os separar. O rst é uma entrada livre como as outras, então o
# BMC também cobre os estados alcançados depois de um reset. Um mutante que só
# difere depois de MUT_DEPTH ciclos seria tomado por equivalente: aumente o
# DEPTH em designs com contadores longos.
#
# multiclock on: o clock é uma entrada como as outras, e cada passo do BMC é
# meio ciclo. Assim um mutante que troca a borda do clock (conta na descida em
# vez da subida) aparece como diferente, que é o que ele é. Por isso a
# profundidade é 2 * MUT_DEPTH passos: MUT_DEPTH ciclos de clock.
#
# Ambiente, vindo do Makefile: MUT_TOP, MUT_DESIGN (o dut.il sem mutação),
# MUT_DEPTH e MUT_TIMEOUT. Um timeout do sby conta como FAIL: sem prova de
# equivalência, o mutante continua na lista.

exec 2>&1
set -u

if ! bash "$SCRIPTS/create_mutated.sh" -o mutated.il; then
    echo "1 SKIP" >output.txt
    exit 0
fi

# Original e mutante são achatados (flatten) em execuções separadas do Yosys,
# cada um num arquivo com um só módulo: no mesmo design, os submódulos dos dois
# teriam os mesmos nomes, e o flatten apaga o que não está abaixo do top.
flat() {
    yosys -q -p "read_rtlil $1; hierarchy -top $MUT_TOP; flatten; rename $MUT_TOP $2; write_rtlil $2.il"
}
if ! { flat "$MUT_DESIGN" gold && flat mutated.il gate; } >flat.log 2>&1; then
    cat flat.log
    echo "1 ERROR" >output.txt
    exit 0
fi

cat >eq.sby <<EOF
[options]
mode bmc
multiclock on
depth $((2 * MUT_DEPTH))
expect pass,fail

[engines]
smtbmc bitwuzla

[script]
read_rtlil gold.il
read_rtlil gate.il
setundef -zero -init gold gate
miter -equiv -flatten -make_assert -ignore_gold_x gold gate miter
hierarchy -top miter

[files]
gold.il
gate.il
EOF

timeout "$MUT_TIMEOUT" sby -f eq.sby >sby.log 2>&1
status=$?

# PASS e FAIL são vereditos. Timeout (124) conta como FAIL, como dito acima.
# Qualquer outra coisa é erro do fluxo, não do testbench: ERROR, e o MCY para.
case "$(cut -d' ' -f1 eq/status 2>/dev/null)" in
PASS) echo "1 PASS" >output.txt ;;
FAIL) echo "1 FAIL" >output.txt ;;
*)
    if [ "$status" = 124 ]; then
        echo "1 FAIL" >output.txt
    else
        tail -n 20 sby.log
        echo "1 ERROR" >output.txt
    fi
    ;;
esac
