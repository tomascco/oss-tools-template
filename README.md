# Template HDL

Ambiente pronto para atividades de sistemas digitais em SystemVerilog: lint, testes com
asserts, testes aleatórios e cobertura, visualização de ondas, verificação de síntese e
geração de bitstream para a placa **Digilent Nexys A7-100T** (Artix-7 XC7A100T).

Tudo, exceto o bitstream, usa ferramentas abertas da
[OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build), instaladas sem root dentro
do próprio repositório por um único comando. O bitstream é gerado pelo Yosys (síntese)
junto com o Vivado (place & route).

## Início rápido

1. **Instale e teste o ambiente** (só na primeira vez; baixa cerca de 700 MB):

   ```sh
   make setup
   ```

2. **Veja as ondas do exemplo**, um contador ([rtl/counter.sv](rtl/counter.sv)) com seu
   testbench ([tb/counter_tb.sv](tb/counter_tb.sv)):

   ```sh
   make waves counter
   ```

   Isso roda o teste, escreve `build/counter-waves/counter.fst` e abre no Surfer.

3. **Crie o seu módulo**: `make new <módulo>` cria os esqueletos de `rtl/<módulo>.sv` e
   `tb/<módulo>_tb.sv`. Preencha os dois, usando o counter como modelo, e rode:

   ```sh
   make test <módulo>
   make waves <módulo>
   ```

   Não precisa mexer no Makefile: os arquivos novos são achados sozinhos. O passo a passo
   completo, até a placa, está em [Começando uma atividade](#começando-uma-atividade).

## Instalação

O host precisa só de `g++` (10 ou mais novo), `make` e `perl`, sem acesso de root.
Para o `make fpga`, também do Vivado (veja [Placa e bitstream](#placa-e-bitstream)).

```sh
make setup
```

É o único passo. Ele roda `make tools`, que baixa a OSS CAD Suite fixada no
`tools.lock` (cerca de 700 MB) para `.tools/`. Depois roda `make lint` e `make test` uma
vez, para provar que o fluxo funciona nesta máquina, e mostra os próximos passos.
Detalhes, como usar outro compilador ou instalar sem acesso ao GitHub, estão em
[docs/environment.md](docs/environment.md).

## Comandos

| Comando | O que faz |
|---|---|
| `make setup` | setup completo: `make tools`, `make lint` e `make test` |
| `make tools` | instala as ferramentas do `tools.lock` em `.tools/` |
| `make tools-prune` | apaga versões da OSS CAD Suite e do ossschem diferentes das do `tools.lock` (pede confirmação; aceita `KEEP="data1 data2"` e `YES=1`) |
| `make lint` | lint de todo o RTL: Verilator `-Wall` e elaboração com sv-elab |
| `make lint <módulo>` | lint de um módulo, por exemplo `make lint counter` |
| `make test` | roda todos os testbenches, mais o `selfcheck`; para na primeira falha |
| `make test <módulo>` | roda um testbench, por exemplo `make test counter` |
| `make selfcheck` | confirma que um `assert` que falha dá código de saída diferente de zero |
| `make synth` | verifica a síntese com o Yosys (`synth_xilinx`); relatório em `build/synth/` |
| `make synth <módulo>` | verifica a síntese de um módulo |
| `make waves <módulo>` | roda o testbench, escreve `build/<módulo>-waves/<módulo>.fst` e abre no Surfer, também quando o teste falha; se ele já está aberto com o arquivo, não abre outro (o Surfer pergunta se recarrega) |
| `VIEWER=gtkwave make waves <módulo>` | abre no GTKWave; `VIEWER=` não abre nada (nem o esquemático), só escreve os arquivos |
| `make coverage <módulo>` | roda o testbench com cobertura e mostra o relatório dos covergroups (`build/<módulo>-coverage/report.txt`) |
| `make schematic <módulo>` | esquemático interativo do RTL ([ossschem](https://github.com/markusdd/ossschem)) em `build/<módulo>-schematic/index.html`, aberto no navegador; sem nome, gera de todos sem abrir |
| `make formal <módulo>` | prova formal das propriedades de `formal/<módulo>_formal.sv` com o SymbiYosys (`prove` por k-indução e `cover`), em `build/<módulo>-formal/`; quando falha, abre o contraexemplo no Surfer; sem nome, roda todos sem abrir |
| `DEPTH=40 make formal <módulo>` | profundidade da prova e do cover, em ciclos (padrão 20) |
| `make mutation <módulo>` | mede o testbench: cria cópias do RTL com um defeito pequeno cada ([MCY](https://github.com/YosysHQ/mcy)) e conta quantas ele reprova; os defeitos que escaparam ficam em `build/<módulo>-mutation/uncovered.txt`, com arquivo e linha |
| `MUTANTS=300 make mutation <módulo>` | quantos mutantes criar (padrão 100) |
| `make xcelium <módulo>` | roda o testbench no Xcelium, como segundo simulador, grava `build/<módulo>-xcelium/<módulo>.vcd` e abre no Surfer; sem nome, roda todos sem ondas (opcional: precisa do `xrun` no `PATH`) |
| `make debug <módulo>` | tudo de uma vez: `lint`, `synth`, `schematic` e **uma** simulação com ondas e cobertura (`build/<módulo>-debug/`); se o teste falhar, as ondas até a falha são gravadas e abertas mesmo assim; abre o Surfer e o esquemático |
| `make fpga` | gera o bitstream de todos os designs em `fpga/` e mostra um resumo (clock máximo, utilização) |
| `make fpga <design>` | gera um design, por exemplo `make fpga blink` (top `fpga/blink_top.sv`) |
| `make new <caminho>` | esqueleto de `rtl/<caminho>.sv`, `tb/<caminho>_tb.sv` e `formal/<caminho>_formal.sv` (`make new logica/meu_modulo`): módulo vazio, testbench com o DUT instanciado (`.*`) e `PASS`, e formal com o `bind` (o `make formal` reprova até ter alguma assertion); nunca sobrescreve |
| `make rename <módulo> <novo>` | renomeia o módulo: move `rtl/`, `tb/`, `formal/` e `sva/` dele (`make rename ram_ctrl memoria/ram_controller` muda também de pasta) e troca o nome, como palavra inteira, em todo o HDL; a troca é textual, então confira com `git diff`; recusa um nome novo que já aparece no HDL |
| `make clean` | apaga `build/` |
| `SEED=N make test` | fixa a seed dos testes aleatórios (padrão: sorteada a cada `make` e impressa) |
| `PLUSARGS="+n=50" make test <módulo>` | repassa plusargs ao testbench (lidos com `$value$plusargs`) |
| `V=1 make test` | mostra os comandos completos do verilator e do yosys |

Os alvos acham sozinhos os módulos em `rtl/`, as assertions em `sva/` e `formal/`, os testbenches em
`tb/` e os designs em `fpga/`, inclusive em subpastas. Arquivos que ainda não declaram um
`module` ou `package` são ignorados; assim que um deles ganha uma assinatura, entra no
lint, na síntese e nos testes sem nenhuma mudança no Makefile.

`lint`, `test`, `synth`, `waves`, `coverage`, `schematic`, `formal`, `mutation`, `xcelium`,
`debug` e `fpga` aceitam vários nomes de uma vez (`make test counter outro`). Para completar nomes com TAB no bash
e no fish, veja [docs/environment.md](docs/environment.md#completar-com-tab).

`make test` é o caminho rápido (é o que o CI roda): sem ondas nem cobertura. Os
testbenches não têm código de ondas: nos builds com trace, o Makefile liga a eles o
[scripts/tb_dump.sv](scripts/tb_dump.sv). Para investigar um módulo, use
`make debug <módulo>`, que compila e roda o testbench uma vez só com ondas e cobertura, em
vez de rodar `test`, `waves` e `coverage` separados (três compilações e três simulações). Detalhes em
[docs/environment.md](docs/environment.md#make-debug).

## Estrutura

```
rtl/            RTL sintetizável: um módulo por arquivo, nome do arquivo = nome do módulo
rtl/pkg/        packages (compilados antes dos módulos)
tb/             testbenches: tb/<módulo>_tb.sv, com top <módulo>_tb
sva/            assertions: sva/<módulo>_sva.sv, ligado ao módulo com bind (só simulação)
formal/         propriedades formais: formal/<módulo>_formal.sv, com bind (só make formal)
fpga/           tops da placa (<design>_top.sv), módulos só de FPGA e os pinos (nexys-a7.xdc)
scripts/        instalação das ferramentas, fluxo do Vivado e completar com TAB
docs/           documentação do ambiente
build/          tudo o que é gerado (ignorado pelo git)
.tools/         ferramentas instaladas pelo make tools (ignorado pelo git)
```

`rtl/`, `tb/`, `sva/`, `formal/` e `fpga/` aceitam subpastas para agrupar os arquivos de um projeto
(`rtl/cpu/cpu_core.sv`, `tb/cpu/cpu_core_tb.sv`). A pasta não entra no
nome: o comando continua `make test cpu_core`. Por isso o mesmo nome de arquivo não
pode aparecer em duas pastas (o Makefile para com um erro dizendo onde estão).

## Começando uma atividade

1. Crie os esqueletos com `make new <módulo>`, ou `make new <projeto>/<módulo>` para
   agrupar os arquivos de um projeto numa subpasta (os comandos continuam usando só o
   nome do módulo). Ele cria, sem sobrescrever nada:
   - `rtl/<módulo>.sv`, só com um comentário a preencher e `module`/`endmodule`;
   - `tb/<módulo>_tb.sv`, com o DUT já instanciado (`.*`) e o `PASS` no fim;
   - `formal/<módulo>_formal.sv`, com o `bind` para as propriedades formais.

   Os três já entram no lint, nos testes e no `make formal`, mesmo vazios.
2. Escreva o módulo em `rtl/<módulo>.sv`. Exemplo: [rtl/counter.sv](rtl/counter.sv).
3. Complete o testbench em `tb/<módulo>_tb.sv`, a partir do modelo
   [tb/counter_tb.sv](tb/counter_tb.sv), que tem testes dirigidos, um teste aleatório
   com modelo de referência e cobertura funcional. O teste passa quando imprime `PASS` e
   chama `$finish`; qualquer `assert` que falha reprova, e terminar sem `PASS` também.
4. Opcional: escreva as assertions do módulo em `sva/<módulo>_sva.sv`, ligadas a ele com
   `bind`. Exemplo: [sva/counter_sva.sv](sva/counter_sva.sv). Elas valem em todo teste
   que usa o módulo, e o Yosys não as vê.
5. Opcional: escreva as propriedades formais em `formal/<módulo>_formal.sv` e rode
   `make formal <módulo>`. Em vez de conferir só os estímulos do testbench, o solver
   procura qualquer sequência de entradas que viole uma assertion. O estilo é mais
   restrito que o de `sva/` (sem `|->`, `|=>` nem `##`); veja o modelo
   [formal/counter_formal.sv](formal/counter_formal.sv). Enquanto o arquivo não tiver
   nenhuma assertion, o `make formal` reprova ("nada foi provado"); se não for usar a
   verificação formal, apague-o.
6. `make lint <módulo>`, `make test <módulo>`, `make waves <módulo>` e
   `make synth <módulo>`, ou tudo de uma vez com `make debug <módulo>`.
7. Opcional: `make mutation <módulo>` mostra o que o testbench ainda deixa passar. Cada
   linha de `build/<módulo>-mutation/uncovered.txt` é um defeito no RTL que nenhum
   `assert` percebeu.
8. Para rodar na placa, crie `fpga/<design>_top.sv`, que instancia o módulo e usa os
   nomes de porta do [fpga/nexys-a7.xdc](fpga/nexys-a7.xdc) (`clk`, `sw[15:0]`,
   `led[15:0]`, `btnc`, `seg[6:0]`, `an[7:0]`...). Exemplo:
   [fpga/blink_top.sv](fpga/blink_top.sv). Depois, `make fpga <design>`.

As regras de estilo do RTL e dos testbenches estão no [AGENTS.md](AGENTS.md).

## Placa e bitstream

O `make fpga` sintetiza o top com o Yosys (`synth_xilinx`, netlist EDIF) e chama o
Vivado em modo batch para place & route e bitstream
([scripts/vivado-impl.tcl](scripts/vivado-impl.tcl)). O resultado fica em
`build/fpga/<design>.bit`, junto com os relatórios de timing e utilização. Se algum
clock não fecha timing, o resumo mostra FAIL e o bitstream não é gerado.

O Vivado é procurado no `PATH` e nos lugares de instalação mais comuns; para outro lugar,
use `make fpga VIVADO=/caminho/bin/vivado`. Ele só é necessário para o `make fpga`: o
resto do fluxo, e o CI, funciona sem ele.

Gravar a placa não faz parte do fluxo. Para isso, abra o Hardware Manager do Vivado e
programe o `build/fpga/<design>.bit`.
