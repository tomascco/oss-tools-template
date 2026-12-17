# Ambiente de desenvolvimento

Detalhes sobre o host e as ferramentas que o [README](../README.md) deixa de fora.

## Pré-requisitos do host

- `g++` 10 ou mais novo (ou `clang++` 5 ou mais novo). O Verilator usa corrotinas do C++20
  para o `--timing`.
- `make`.
- `perl`, porque o executável `verilator` é um script Perl.
- Opcional: `ccache`. Se estiver no PATH, o Makefile usa automaticamente (veja [ccache](#ccache)).
- Só para o `make fpga`: Vivado (veja [Vivado](#vivado)).

Não é preciso acesso de root. Se o compilador do sistema for velho demais, o
`make tools` lista as alternativas: um `gcc-toolset` já instalado pelo administrador, ou o
`gxx` do conda-forge via micromamba. Para escolher outro compilador:

```sh
CXX=/opt/rh/gcc-toolset-12/root/usr/bin/g++ make tools
CXX=/opt/rh/gcc-toolset-12/root/usr/bin/g++ make test
```

## Como o `make tools` funciona

O `make tools` baixa a release da [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build)
fixada no `tools.lock`, confere o SHA-256 e extrai em `.tools/` (dentro do repositório,
ignorado pelo git). Depois disso, o `make test` funciona de qualquer shell, fish incluído,
sem ativar ambiente nenhum: o próprio Makefile põe `.tools/oss-cad-suite-<data>/bin` no
`PATH`. A suíte também traz o GTKWave e o Surfer, então não é preciso instalar nada à
parte para ver ondas.

O `make tools` também instala o [ossschem](https://github.com/markusdd/ossschem), usado
pelo `make schematic` e pelo `make debug`, em `.tools/ossschem-<versão>/`, com a versão e
o SHA-256 do `tools.lock`. O release linux-x64 traz o próprio Node, então o host não
precisa de nada a mais. Sem acesso ao GitHub, use
`OSSSCHEM_TGZ=/caminho/ossschem-<versão>-linux-x64.tar.gz make tools`.

- Rodar o `make tools` de novo não baixa nada.
- A instalação é atômica. Se for interrompida (Ctrl+C), nada fica pela metade; basta rodar
  de novo.
- **Sem acesso ao GitHub** (por exemplo, atrás de um proxy): baixe o `.tgz` em outra
  máquina e rode `TGZ=/caminho/oss-cad-suite-linux-x64-AAAAMMDD.tgz make tools`. O
  SHA-256 é conferido do mesmo jeito.
- Para manter as ferramentas fora do repositório (por exemplo, para compartilhar uma
  instalação entre vários clones), passe `TOOLS_ROOT=/outro/lugar` em todo comando.
- Para remover tudo, apague `.tools/`. Um `git clean -fdx` também apaga, e o próximo
  `make tools` baixa uns 700 MB de novo.

Fixada hoje: **2026-12-14**, com Verilator 5.055 (devel, depois do 5.054),
Yosys 0.71+245 e z3 4.15.5. O frontend **sv-elab** (`read_slang`) vem **embutido** no
Yosys, então o Makefile não precisa de `-m slang`. O Makefile detecta os dois casos
(embutido ou plugin) e falha com uma mensagem clara se o `read_slang` faltar.
Ele nunca cai para `read_verilog -sv`. Para fixar outra versão, veja
[Atualizando a pilha](#atualizando-a-pilha).

## Atualizando a pilha

1. Escolha uma data em <https://github.com/YosysHQ/oss-cad-suite-build/releases>.
2. Baixe o `.tgz` linux-x64 dela e rode `sha256sum` nele.
3. Troque `OSS_CAD_SUITE_DATE` e `OSS_CAD_SUITE_SHA256` no `tools.lock`.
4. Rode `make tools`.

A versão antiga continua em `.tools/`, porque outro branch pode estar fixado nela. Para
apagá-la, rode `make tools-prune`.

Para o ossschem é igual: troque `OSSSCHEM_VERSION` e `OSSSCHEM_SHA256` (do
`ossschem-<versão>-linux-x64.tar.gz` do [release](https://github.com/markusdd/ossschem/releases))
e rode `make tools`. O ossschem lê a saída `--json-only` do Verilator, cujo formato muda
entre versões, então ao trocar o Verilator ou o ossschem confira se o `make schematic`
continua funcionando. Fixado hoje: **0.9.0**, testado pelo autor com o Verilator 5.046 e
5.050; aqui gera os esquemáticos com o 5.055 sem erro.

## Esquemático

`make schematic <módulo>` roda o ossschem sobre o RTL (com `-DSYNTHESIS`, como o lint e a
síntese) e escreve uma página HTML interativa em `build/<módulo>-schematic/index.html`, que
abre no navegador padrão (`xdg-open`) ou no da variável `BROWSER`. É o esquemático do RTL
como foi escrito (processos, instâncias, expressões), não o netlist do Yosys. Na página:
duplo clique (ou `E`) expande uma instância, `F`/`B` seguem um sinal para a frente ou para
trás, `H` mostra os atalhos.

Sem nome, `make schematic` gera o de todos os módulos e não abre nada. `VIEWER=` também
impede de abrir.

No VS Code, a extensão do ossschem (o `.vsix` do mesmo
[release](https://github.com/markusdd/ossschem/releases)) junto com a
[vaporview](https://marketplace.visualstudio.com/items?itemName=lramseyer.vaporview) liga o
esquemático às ondas: um sinal selecionado no esquemático vai para a onda, e vice-versa. A
extensão não é instalada pelo `make tools`.

## make debug

O `make debug <módulo>` junta tudo o que se quer de um módulo numa chamada só:

1. `lint`, `synth` e `schematic` do módulo de `rtl/` com o mesmo nome (se existir);
2. **um** build do testbench com trace FST e cobertura (`--coverage-user`), rodado **uma**
   vez.

Tudo fica em `build/<módulo>-debug/`: as ondas (`<módulo>.fst`), a cobertura
(`coverage.dat`) e o relatório (`report.txt`). Na tela aparecem o total de cobertura do
testbench e o de cada covergroup. Com o nome na linha de comando, o Surfer e o esquemático
abrem no fim. Sem nome, roda o de todos os testbenches e não abre nada.

**Quando o teste falha** (num `$fatal` ou num `assert`), o `make debug` não para: as ondas
até o ponto da falha ficam no FST, o Surfer abre, e só então o make sai com erro, mostrando
o comando que reproduz a rodada (`SEED=N make debug <módulo>`). Os outros alvos param na
falha. O FST fica válido porque, no `$fatal`, o runtime do Verilator fecha o arquivo antes
de terminar o processo.

Trace e cobertura deixam a simulação mais lenta, e o FST de uma simulação longa pode ficar
grande. Por isso o `make test` continua sem os dois, e os alvos `waves` e `coverage`
continuam existindo para quando só um deles interessa. Como o `make debug`, o `make waves`
abre as ondas até a falha quando o teste falha.

## Teste de mutação

O `make coverage` diz o que o testbench exercitou; o `make mutation <módulo>` diz o que ele
**verifica**. O [MCY](https://github.com/YosysHQ/mcy) cria cópias do RTL com um defeito
pequeno cada (um bit invertido, uma constante no lugar de um sinal) e roda o testbench em
cada uma. Um mutante que passa é um defeito que nenhum `assert` percebeu.

Tudo fica em `build/<módulo>-mutation/`:

- `uncovered.txt`: os que escaparam, com `arquivo:linha`. É a lista do que falta testar.
- `equivalent.txt`: os que escaparam porque não mudam nenhuma saída em `DEPTH` ciclos
  (padrão 20). Nenhum testbench os pegaria, então ficam fora da conta. Num design com
  contadores longos, aumente o `DEPTH`: um defeito que só aparece depois disso seria tomado
  por equivalente.
- `tasks/<id>/`: o netlist e os logs de cada mutante.

`MUTANTS=N` muda a quantidade (padrão 100), `SEED=N` repete a mesma rodada e
`MUTATION_TIMEOUT=N` muda o limite, em segundos, de cada simulação e de cada prova (padrão
60). O testbench precisa instanciar o módulo exatamente uma vez, logo abaixo dele. A nota
não reprova o make.

## Xcelium

O `make xcelium <módulo>` roda o mesmo testbench no Xcelium, da Cadence, como segundo
simulador. É opcional: o `make tools` não o instala, e o `make test` e o CI não o usam.

- **Onde o Makefile procura:** no `PATH`. Para outro lugar:
  `make xcelium <módulo> XRUN=/caminho/bin/xrun`.
- **Só os arquivos do testbench:** o `slang` lista antes o que o testbench usa, porque o
  Xcelium é mais rígido que o Verilator, e um erro num módulo de outro projeto reprovaria
  este.
- **Ondas:** com nome, grava `build/<módulo>-xcelium/<módulo>.vcd` e abre no Surfer. O VCD
  só guarda bits, então o [scripts/vcd-enums.py](../scripts/vcd-enums.py) acrescenta os
  nomes dos enums.
- **Modelos em Verilog puro:** arquivos `.v` em `rtl/`, como os modelos de memória das
  bibliotecas de ASIC, só entram aqui. O lint, os testes do Verilator e a síntese não os
  leem.

## Vivado

O `make fpga` é o único alvo que usa o Vivado, e só para place & route e bitstream. A
síntese é do Yosys (`synth_xilinx`), que entrega um netlist EDIF
(`build/fpga/<design>_top.edf`); o [scripts/vivado-impl.tcl](../scripts/vivado-impl.tcl)
lê esse netlist e os pinos de `fpga/nexys-a7.xdc`, roda `opt_design`, `place_design` e
`route_design`, escreve os relatórios e, se o timing fecha, o bitstream.

- **Onde o Makefile procura:** no `PATH` e em `/tools/Xilinx`, `/opt/Xilinx` e
  `/tools/installs/Xilinx` (pega a versão mais nova). Para outro lugar:
  `make fpga VIVADO=/caminho/bin/vivado`. O `make help` mostra qual foi encontrado.
- **Versão e licença:** testado com o Vivado 2024.2. A XC7A100T é coberta pela edição
  gratuita (Vivado ML Standard).
- **Arquivos em `build/fpga/`:** `<design>.bit` (bitstream), `<design>-util.rpt`
  (utilização), `<design>-timing.rpt` (timing completo), `<design>-vivado.log` (log do
  Vivado) e `<design>-synth.log` (log do Yosys).
- **Pinos:** o XDC tem todos os pinos da placa ativos. Restrições de portas que não
  existem no top viram mensagens INFO. Já uma porta do top que não existe no XDC, como um
  nome digitado errado, faz o bitstream falhar no DRC (UCIO-1 ou NSTD-1), e o resumo mostra
  qual porta é.
- **Gravar a placa** não faz parte do fluxo: use o Hardware Manager do Vivado com o
  `build/fpga/<design>.bit`.

## ccache

Se o `ccache` estiver instalado, o Makefile o usa para compilar o C++ gerado pelo
Verilator. O cache fica em `.tools/ccache` e é limitado a 1 GB. Sem o `ccache`, nada muda.

## Completar com TAB

`scripts/completion/` tem completação para bash e fish: `make <TAB>` lista os alvos,
`make test <TAB>` (e `waves`, `coverage`, `debug`, `mutation`, `xcelium`) os testbenches,
`make lint <TAB>` (e `synth`, `schematic`, `rename`) os módulos do RTL, `make fpga <TAB>`
os designs e `make formal <TAB>` as provas formais. Dentro de um clone do template os nomes vêm direto de `rtl/`, `tb/`,
`formal/` e `fpga/` (com as subpastas); em qualquer outro lugar o `make` mantém a completação de sempre. Nada é
instalado: basta uma linha na configuração do seu shell.

- **bash**, no `~/.bashrc` (depois de carregar o bash-completion):

  ```sh
  source /caminho/do/repositorio/scripts/completion/hdl.bash
  ```

- **fish**, no `~/.config/fish/config.fish`:

  ```fish
  set -p fish_complete_path /caminho/do/repositorio/scripts/completion
  ```

Outros repositórios que embrulham a completação do `make` do mesmo jeito podem ficar ativos ao mesmo tempo: cada um só responde dentro do próprio clone
(ele confere a primeira linha do `Makefile`) e repassa o resto à completação carregada
antes dele, em qualquer ordem, no bash e no fish. No fish, isso vale enquanto todos os
`make.fish` do `fish_complete_path` encadearem assim; um que não encadeie esconde os que
vêm depois dele.

## Testbenches

O `tb/counter_tb.sv` é o modelo para os outros. Tem testes dirigidos, um teste aleatório
com uma classe `rand` e um modelo de referência, e um covergroup. As limitações do
Verilator encontradas até agora estão [abaixo](#limitações-do-verilator).

Código auxiliar de um testbench, como um modelo de referência escrito como classe, fica num
`.svh` na mesma pasta e entra com `` `include ``:

```systemverilog
`include "cpu_model.svh"   // tb/cpu/cpu_model.svh

module cpu_core_tb;
```

Só o `_tb.sv` é compilado, e a pasta dele vai para o `-I` do Verilator (que não procura
includes na pasta de quem inclui). Assim, as classes de um projeto não aparecem nos
testbenches de outro.

## Limitações do Verilator

Conferidas com o Verilator 5.055:

- **`get_coverage()` por coverpoint não é suportado** ("Unsupported: 'get_coverage'
  of coverpoint or cross"). Só funciona o `get_coverage()` do covergroup inteiro. O relatório por
  coverpoint fica desativado atrás de `` `define COVERPOINT_REPORT `` no testbench.
- Mesmo sem `-Wall`, alguns avisos do Verilator são erros. Por exemplo, usar o valor de
  retorno do `randomize()` (um `int`) direto como condição dá `WIDTHTRUNC`: escreva
  `assert (obj.randomize() == 1)`.
