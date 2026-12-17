# vcd-enums: põe os nomes dos enums num VCD que não os tem.
#
#   tabbypy3 scripts/vcd-enums.py <ast.json> <entrada.vcd> <saída.vcd>
#
# Usado pelo `make xcelium <módulo>`. O VCD guarda só bits: um `fsm_t state`
# aparece como um `reg [3:0]`, e o Surfer mostra 0011 em vez de
# WRITE_REQUEST. O FST do Verilator (make waves) não tem esse problema porque
# o FST tem tabelas de enum, e o GTKWave definiu um jeito de levar essas tabelas
# para o VCD, com atributos que o Surfer entende:
#
#   $attrbegin misc 07 fsm_t 3 IDLE RUN DONE 00 01 10 1 $end   (tabela 1)
#   ...
#   $attrbegin misc 07 "" 1 $end                               (usa a tabela 1)
#   $var reg 2 ! state [1:0] $end
#
# A tabela traz o nome do tipo, a quantidade de valores, os nomes, os valores
# em binário e um número (handle). A referência antes de um $var liga aquele
# sinal à tabela. É o mesmo formato que o `fst2vcd -e` escreve.
#
# O Xcelium não escreve esses atributos, então os tipos vêm do slang: o
# `--ast-json` dele descreve a hierarquia elaborada (cada instância, com as
# variáveis e o tipo de cada uma). Este script acha as variáveis cujo tipo é um
# enum, monta uma tabela por tipo e insere as tabelas e as referências no
# cabeçalho do VCD. As mudanças de valor (o corpo do VCD) são copiadas sem
# alteração.
#
# É Python (o da OSS CAD Suite) só porque precisa ler JSON, que o Perl do host
# não lê sem módulos extras. Não é teste.

import json
import re
import sys


def index_by_addr(node, table):
    """Guarda todo nó do AST que tem "addr", para resolver as referências.

    Um tipo com nome aparece no AST como "<addr> <nome>" (texto), apontando
    para o nó onde foi declarado (um TypeAlias ou o próprio EnumType).
    """
    if isinstance(node, dict):
        if "addr" in node:
            table[node["addr"]] = node
        for value in node.values():
            index_by_addr(value, table)
    elif isinstance(node, list):
        for value in node:
            index_by_addr(value, table)


def resolve_enum(type_ref, nodes):
    """Devolve o nó EnumType de um tipo, ou None se o tipo não é enum."""
    for _ in range(32):  # um typedef de typedef de ... (limite contra laço)
        if isinstance(type_ref, str):
            addr = type_ref.split(" ", 1)[0]
            if not addr.isdigit() or int(addr) not in nodes:
                return None  # tipo embutido, como "logic" ou "int"
            type_ref = nodes[int(addr)]
        if not isinstance(type_ref, dict):
            return None
        kind = type_ref.get("kind")
        if kind == "EnumType":
            return type_ref
        if kind == "TypeAlias":
            type_ref = type_ref.get("target")
            continue
        return None
    return None


def parse_value(text):
    """Converte um literal do slang ("4'b10", "32'sd3") em (largura, inteiro)."""
    match = re.fullmatch(r"(\d+)'s?([bodh])([0-9a-fA-F_]+)", text)
    if not match:
        return None
    width, base, digits = match.groups()
    radix = {"b": 2, "o": 8, "d": 10, "h": 16}[base]
    return int(width), int(digits.replace("_", ""), radix)


def collect_enum_vars(node, path, nodes, found):
    """Percorre as instâncias e anota {caminho hierárquico: EnumType}.

    O caminho é o mesmo que aparece no VCD: os $scope aninhados mais o nome
    do sinal (cpu_core_tb.dut.state).
    """
    kind = node.get("kind")
    name = node.get("name", "")
    if kind == "Instance" and isinstance(node.get("body"), dict):
        child_path = path + [name]
        for member in node["body"].get("members", []):
            collect_enum_vars(member, child_path, nodes, found)
    elif kind in ("GenerateBlock", "GenerateBlockArray") and name:
        # Blocos de generate viram um $scope com o nome do bloco.
        for member in node.get("members", []):
            collect_enum_vars(member, path + [name], nodes, found)
    elif kind in ("Variable", "Net"):
        enum = resolve_enum(node.get("type"), nodes)
        if enum is not None:
            found[".".join(path + [name])] = enum


def build_table(enum):
    """Monta a linha da tabela no formato do GTKWave, sem o handle."""
    names, values = [], []
    for member in enum.get("members", []):
        parsed = parse_value(member.get("value", ""))
        if parsed is None:
            return None  # valor com x/z: deixa este enum sem tabela
        width, value = parsed
        names.append(member["name"])
        values.append(format(value, "0%db" % width))
    if not names:
        return None
    return "%s %d %s %s" % (enum.get("name") or "enum", len(names), " ".join(names), " ".join(values))


def main():
    ast_file, vcd_in, vcd_out = sys.argv[1:4]
    with open(ast_file) as f:
        ast = json.load(f)

    nodes = {}
    index_by_addr(ast, nodes)
    found = {}
    for member in ast.get("design", {}).get("members", []):
        if member.get("kind") == "Instance":  # os tops (o testbench)
            collect_enum_vars(member, [], nodes, found)

    # Uma tabela por tipo de enum, com handles 1, 2, 3...
    handles, tables = {}, []
    var_handle = {}
    for path, enum in found.items():
        if enum["addr"] not in handles:
            table = build_table(enum)
            if table is None:
                continue
            handles[enum["addr"]] = len(tables) + 1
            tables.append(table)
        var_handle[path] = handles[enum["addr"]]

    scopes = []
    tables_written = False
    with open(vcd_in) as src, open(vcd_out, "w") as dst:
        for line in src:
            tokens = line.split()
            if tokens[:1] == ["$scope"]:
                # As tabelas vão antes do primeiro $scope, como no fst2vcd.
                if not tables_written:
                    for handle, table in enumerate(tables, 1):
                        dst.write("$attrbegin misc 07 %s %d $end\n" % (table, handle))
                    tables_written = True
                scopes.append(tokens[2])
            elif tokens[:1] == ["$upscope"]:
                scopes.pop()
            elif tokens[:1] == ["$var"] and len(tokens) >= 5:
                path = ".".join(scopes + [tokens[4]])
                if path in var_handle:
                    dst.write('$attrbegin misc 07 "" %d $end\n' % var_handle[path])
            dst.write(line)
            if tokens[:1] == ["$enddefinitions"]:
                # Daqui em diante só há mudanças de valor: copia em blocos.
                while True:
                    chunk = src.read(1 << 20)
                    if not chunk:
                        break
                    dst.write(chunk)
                break

    print("enums no VCD: %d sinais, %d tipos" % (len(var_handle), len(tables)))


if __name__ == "__main__":
    main()
