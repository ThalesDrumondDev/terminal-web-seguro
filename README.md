# Terminal Web Seguro

Acesso ao terminal de um servidor Ubuntu caseiro diretamente pelo navegador do celular, restrito a uma rede privada Tailscale, autenticado por senha e integrado como card em uma homepage de estudos — sem abrir nenhuma porta no roteador.

---

## O problema

Gerenciar um servidor caseiro (homelab) fora de casa pelo celular costuma exigir aplicativos SSH dedicados ou, em configurações descuidadas, expor portas diretamente para a internet pública — aumentando drasticamente a superfície de ataque.

## A solução e arquitetura

O projeto combina **ttyd** (terminal web leve via WebSocket) gerenciado pelo **systemd**, escutando **exclusivamente** no IP privado da rede **Tailscale**, protegido por autenticação básica (`-c`), e integrado ao painel **Homepage** com montagem dinâmica do endereço no lado do cliente.

```mermaid
flowchart LR
    A["Celular (navegador)"] -->|"Rede privada Tailscale"| B["Homepage (card Terminal Web)"]
    B -->|"Nova aba: http://HOST_ATUAL:7681"| C["ttyd (porta 7681, somente IP_TAILSCALE)"]
    C -->|"HTTP 401 sem credenciais / 200 com senha"| D["bash de login (SEU_USUARIO)"]
```

## Tecnologias

- **Ubuntu Linux** (ambiente do servidor)
- **ttyd** (terminal web em C/libwebsockets)
- **systemd** (gerenciamento do serviço e inicialização automática no boot)
- **Tailscale** (rede mesh privada via WireGuard)
- **Homepage** (`gethomepage`) (painel inicial com card de acesso)

## Decisões de segurança

| Decisão | Por quê |
|---|---|
| **Escutar apenas no IP do Tailscale (`-i IP_TAILSCALE`)** | Impede acesso pela rede pública ou interfaces inesperadas (`0.0.0.0`). Se o Tailscale cair, o script aborta a inicialização. |
| **Autenticação obrigatória (`-c`)** | Mesmo dentro da rede privada, ninguém abre o shell sem usuário e senha. |
| **Execução com usuário comum (`SEU_USUARIO`)** | Evita expor diretamente um shell `root` no navegador, reduzindo o impacto em caso de uso indevido. |
| **Credencial fora do repositório (`chmod 600`)** | O arquivo `credentials.env` fica em `/home/SEU_USUARIO/.config/ttyd/`, nunca versionado no Git e nunca escrito na unit do `systemd`. |
| **Nenhuma porta aberta no roteador** | Todo o tráfego ocorre dentro da tailnet, sem encaminhamento de portas nem exposição pública. |
| **Link dinâmico no frontend** | O card da Homepage não fixa IP nem domínio real no código-fonte. |

## Pré-requisitos

- Servidor Ubuntu com `systemd` e `python3`
- Usuário comum com permissão de `sudo`
- **Tailscale** instalado, autenticado e conectado (tanto no servidor quanto no celular)
- *(Opcional)* Painel **Homepage** já instalado para exibir o card na tela inicial

## Instalação

1. Clone este repositório em uma pasta separada no servidor:
   ```bash
   git clone https://github.com/ThalesDrumondDev/terminal-web-seguro.git
   cd terminal-web-seguro
   ```

2. Execute o instalador idempotente:
   ```bash
   ./install.sh
   ```

   O script irá:
   - Verificar se o Tailscale está instalado e conectado (interrompe caso não esteja)
   - Instalar o `ttyd` se ainda não estiver presente
   - Gerar uma senha forte (ou solicitar uma sem exibir na tela)
   - Salvar as credenciais fora do repositório, com permissão `600`
   - Criar o script de inicialização (`chmod 700`) e a unit `/etc/systemd/system/ttyd.service`
   - Habilitar e iniciar o serviço no boot
   - Testar automaticamente se o acesso sem autenticação retorna `HTTP 401`

3. No celular conectado à sua rede Tailscale, acesse:
   ```text
   http://SEU_SERVIDOR:7681
   ```
   *(ou `http://IP_TAILSCALE:7681`)*

## Integração com a Homepage

1. Copie o card de `homepage/services.example.yaml` para o seu `config/services.yaml`.
2. Copie o conteúdo de `homepage/custom.example.js` para o seu `config/custom.js`.
3. O link do card usa o placeholder `http://HOST_ATUAL:7681` no YAML e é reescrito dinamicamente no navegador para:
   ```javascript
   `http://${window.location.hostname}:7681`
   ```
   Assim, nenhum IP real ou senha vai para os arquivos de configuração da Homepage.

## Testes realizados

Verificações executadas em ambiente real:

- **Status do serviço (`systemctl status ttyd`):** ativo (`active (running)`) e habilitado para iniciar no boot (`enabled`).
- **Escuta de rede (`ss -tlnp`):** porta `7681` vinculada exclusivamente ao endereço `IP_TAILSCALE:7681` (sem `0.0.0.0`).
- **Acesso sem autenticação:** `HTTP 401` (acesso bloqueado conforme esperado).
- **Acesso com autenticação válida:** `HTTP 200` (terminal acessível).
- **Sanitização da unit:** confirmado que `/etc/systemd/system/ttyd.service` não contém a senha em texto plano (lê via `EnvironmentFile`).

## Comandos de gerenciamento

```bash
# Ver status
sudo systemctl status ttyd

# Reiniciar (ex.: após trocar a senha em ~/.config/ttyd/credentials.env)
sudo systemctl restart ttyd

# Parar
sudo systemctl stop ttyd

# Acompanhar logs em tempo real
sudo journalctl -u ttyd -f
```

## Limitações honestas

- **HTTP com autenticação básica:** a autenticação básica do `ttyd` trafega em HTTP dentro da rede Tailscale. Na prática, a confidencialidade depende da criptografia de ponta a ponta fornecida pelo Tailscale (WireGuard).
- **Acesso ao shell do usuário:** quem possuir a senha terá acesso completo ao shell de `SEU_USUARIO` (inclusive aos arquivos e permissões desse usuário). Por isso, a senha deve ser longa, única e trocada imediatamente em caso de suspeita de vazamento.
- **Credencial visível na lista de processos:** o `ttyd` recebe a credencial pelo argumento `-c`, então ela pode ser vista por outros usuários locais da máquina (ex.: em `ps aux`). Em um servidor doméstico de um único usuário o impacto é mínimo, mas em máquina compartilhada isso deve ser considerado.

## Melhorias futuras

- Publicar o `ttyd` atrás de proxy reverso com HTTPS nativo (ex.: `tailscale serve` ou Caddy interno).
- Autenticação via chave/SSO ou proxy com 2FA na frente do terminal.
- Restrição adicional por ACLs do Tailscale permitindo a porta `7681` apenas para dispositivos específicos (ex.: o próprio celular).
- Rotação periódica automatizada de credenciais e alertas de acesso via logs.

## Estrutura do projeto

```text
terminal-web-seguro/
├── README.md
├── install.sh
├── .env.example
├── .gitignore
├── systemd/
│   └── ttyd.service.example
└── homepage/
    ├── services.example.yaml
    └── custom.example.js
```
