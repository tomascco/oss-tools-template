#!/usr/bin/env bash
# Resumo do `make mutation <módulo>`, rodado dentro de build/<módulo>-mutation/
# depois do `mcy run`. Uso: mutation-summary.sh <módulo>
#
# O `mcy list --details` dá, para cada mutante, a etiqueta e o comando
# `mutate` que o criou, com a origem no RTL (-src arquivo:linha.coluna):
#
#   29: UNCOVERED
#     mutate -mode const0 -module counter -cell $procmux$8 -port B -portbit 1 -src rtl/counter.sv:23.13-23.21 ...
#
# Este script:
#   - tira da conta os INVALID (mutantes que o Yosys não conseguiu montar),
#     os EQUIV (nenhuma saída muda; listados em equivalent.txt, no mesmo
#     formato) e o mutante "-mode none" (o design original, que o MCY
#     sempre inclui e que passa no testbench por definição);
#   - imprime quantos mutantes o testbench pegou;
#   - grava em uncovered.txt os que escaparam, um por linha, no formato
#     arquivo:linha  modo  alvo, que o editor abre com clique, seguido do
#     comando mutate completo (para repetir à mão, se precisar);
#   - mostra os 5 primeiros na tela.

set -u
top=$1

mcy list --details 2>/dev/null | awk -v top="$top" '
    # Linha "29: UNCOVERED": começa um mutante novo.
    /^[0-9]+: / { id = $1; sub(/:$/, "", id); tag = $2; next }
    /^  mutate / {
        if ($0 ~ / -mode none/) next
        mode = ""; src = ""; wire = ""; wbit = ""; cell = ""; port = ""; pbit = ""
        for (i = 2; i <= NF; i++) {
            if ($i == "-mode")    mode = $(i + 1)
            if ($i == "-wire")    wire = $(i + 1)
            if ($i == "-wirebit") wbit = $(i + 1)
            if ($i == "-cell")    cell = $(i + 1)
            if ($i == "-port")    port = $(i + 1)
            if ($i == "-portbit") pbit = $(i + 1)
            # O primeiro -src é o mais específico; corta a coluna (23.13-23.21 -> 23).
            if ($i == "-src" && src == "") { src = $(i + 1); sub(/\.[0-9].*$/, "", src) }
        }
        if (tag == "INVALID") { invalid++; next }
        target = (wire != "") ? wire "[" wbit "]" : cell " " port "[" pbit "]"
        cmd = $0; sub(/^  /, "", cmd)
        if (tag == "EQUIV") {
            printf "%-34s %-7s %s\n    %s\n", src, mode, target, cmd > "equivalent.txt"
            equiv++
            next
        }
        total++
        if (tag == "COVERED") { covered++; next }
        printf "%-34s %-7s %s\n    %s\n", src, mode, target, cmd > "uncovered.txt"
        if (uncovered < 5) first = first sprintf("  %-34s %-7s %s\n", src, mode, target)
        uncovered++
    }
    END {
        if (total + equiv + invalid == 0) { print "mutation " top ": nenhum mutante foi gerado"; exit 1 }
        if (total == 0) { print "mutation " top ": nenhum mutante muda alguma saída (todos equivalentes ou inválidos)"; exit 0 }
        printf "mutation %s: o testbench pegou %d de %d mutantes (%.1f%%)\n",
               top, covered, total, 100.0 * covered / total
        if (uncovered > 0) printf "mutantes que escaparam (lista em build/%s-mutation/uncovered.txt):\n%s", top, first
        if (uncovered > 5) printf "  ... e mais %d\n", uncovered - 5
        if (equiv > 0) printf "(%d mutantes equivalentes, em que nenhuma saída muda, ficaram fora da conta: build/%s-mutation/equivalent.txt)\n", equiv, top
        if (invalid > 0) printf "(%d mutantes que o Yosys não conseguiu montar ficaram fora da conta)\n", invalid
    }
'
status=$?
[ -f uncovered.txt ] || : >uncovered.txt
[ -f equivalent.txt ] || : >equivalent.txt
exit $status
