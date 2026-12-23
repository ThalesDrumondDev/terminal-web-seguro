#!/usr/bin/env bash
set -euo pipefail

# Instalador idempotente do ttyd restrito à interface do Tailscale.
# Não contém dados reais fixos: detecta usuário e IP do Tailscale em tempo de execução.

TARGET_USER="${SUDO_USER:-$USER}"
if [ "$TARGET_USER" = "root" ]; then
  echo "Erro: execute este script a partir de um usuário comum (com sudo quando necessário), nunca como root." >&2
  exit 1
fi

TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
if [ -z "$TARGET_HOME" ] || [ ! -d "$TARGET_HOME" ]; then
  echo "Erro: não foi possível determinar o diretório home de $TARGET_USER." >&2
  exit 1
fi

TTYD_PORT="${TTYD_PORT:-7681}"
CONFIG_DIR="$TARGET_HOME/.config/ttyd"
CRED_FILE="$CONFIG_DIR/credentials.env"
START_SCRIPT="$CONFIG_DIR/start-ttyd.sh"
UNIT_FILE="/etc/systemd/system/ttyd.service"

# 1. Verifica se o Tailscale está instalado e conectado
if ! command -v tailscale >/dev/null 2>&1; then
  echo "Erro: Tailscale não está instalado. Instale e conecte o Tailscale antes de continuar." >&2
  exit 1
fi

TS_BIN="$(command -v tailscale)"
TS_IP="$("$TS_BIN" ip -4 2>/dev/null | head -n1 || true)"
if [ -z "$TS_IP" ]; then
  echo "Erro: Tailscale não está conectado ou não possui IPv4 ativo. Abortando para não expor a porta." >&2
  exit 1
fi

echo "Tailscale conectado. IPv4 detectado dinamicamente (não será gravado em disco)."

# 2. Instala o ttyd se ainda não existir
if ! command -v ttyd >/dev/null 2>&1; then
  echo "Instalando ttyd..."
  sudo apt-get update
  sudo apt-get install -y ttyd
else
  echo "ttyd já instalado: $(command -v ttyd)"
fi
TTYD_BIN="$(command -v ttyd)"

# 3. Cria diretório de configuração fora do repositório
mkdir -p "$CONFIG_DIR"
chown "$TARGET_USER:$TARGET_USER" "$CONFIG_DIR"
chmod 700 "$CONFIG_DIR"

# 4. Cria ou reaproveita o arquivo de credenciais (permissão 600)
if [ -f "$CRED_FILE" ]; then
  echo "Arquivo de credenciais já existe em $CRED_FILE — mantendo o atual."
  chmod 600 "$CRED_FILE"
  chown "$TARGET_USER:$TARGET_USER" "$CRED_FILE"
else
  echo "Nenhuma senha encontrada em $CRED_FILE."
  read -r -p "Deseja gerar uma senha forte automaticamente? [S/n]: " CHOICE
  CHOICE="${CHOICE:-S}"
  if [[ "$CHOICE" =~ ^[Nn]$ ]]; then
    read -r -s -p "Digite a senha para o usuário $TARGET_USER: " TTYD_PASS
    echo ""
    read -r -s -p "Confirme a senha: " TTYD_PASS_CONFIRM
    echo ""
    if [ -z "$TTYD_PASS" ] || [ "$TTYD_PASS" != "$TTYD_PASS_CONFIRM" ]; then
      echo "Erro: senha vazia ou confirmação diferente." >&2
      exit 1
    fi
    GENERATED=0
  else
    TTYD_PASS="$(python3 -c 'import secrets, string; a = string.ascii_letters + string.digits; print("".join(secrets.choice(a) for _ in range(28)))')"
    GENERATED=1
  fi

  umask 077
  printf 'TTYD_CRED=%s:%s\n' "$TARGET_USER" "$TTYD_PASS" > "$CRED_FILE"
  chown "$TARGET_USER:$TARGET_USER" "$CRED_FILE"
  chmod 600 "$CRED_FILE"
  echo "Credenciais salvas em $CRED_FILE (permissão 600)."

  if [ "$GENERATED" -eq 1 ]; then
    echo "========================================"
    echo "Usuário: $TARGET_USER"
    echo "Senha gerada (anote agora): $TTYD_PASS"
    echo "========================================"
  fi
fi

# 5. Cria o script de inicialização (permissão 700)
cat > "$START_SCRIPT" << SCRIPT_EOF
#!/usr/bin/env bash
set -euo pipefail

TS_IP="\$("$TS_BIN" ip -4 | head -n1)"
if [ -z "\$TS_IP" ]; then
  echo "Erro: Tailscale IPv4 indisponível. Abortando para não expor a porta." >&2
  exit 1
fi

if [ -z "\${TTYD_CRED:-}" ]; then
  echo "Erro: TTYD_CRED não definido." >&2
  exit 1
fi

exec "$TTYD_BIN" -W -i "\$TS_IP" -p "$TTYD_PORT" -c "\$TTYD_CRED" /bin/bash -l
SCRIPT_EOF
chown "$TARGET_USER:$TARGET_USER" "$START_SCRIPT"
chmod 700 "$START_SCRIPT"

# 6. Cria a unit do systemd (sem senha e sem IP fixo)
TARGET_GROUP="$(id -gn "$TARGET_USER")"
TMP_UNIT="$(mktemp)"
cat > "$TMP_UNIT" << UNIT_EOF
[Unit]
Description=ttyd Web Terminal (somente Tailscale)
After=network-online.target tailscaled.service
Wants=network-online.target tailscaled.service

[Service]
Type=simple
User=$TARGET_USER
Group=$TARGET_GROUP
EnvironmentFile=$CRED_FILE
ExecStart=$START_SCRIPT
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT_EOF

sudo install -m 644 "$TMP_UNIT" "$UNIT_FILE"
rm -f "$TMP_UNIT"

# 7. Habilita e reinicia o serviço
sudo systemctl daemon-reload
sudo systemctl enable ttyd
sudo systemctl restart ttyd

# 8. Testa se sem autenticação retorna 401
sleep 1
HTTP_CODE="$(curl -sS -o /dev/null -w '%{http_code}' "http://${TS_IP}:${TTYD_PORT}/" || true)"
echo "Teste sem autenticação em IP_TAILSCALE:${TTYD_PORT} -> HTTP ${HTTP_CODE}"
if [ "$HTTP_CODE" = "401" ]; then
  echo "Sucesso: serviço ativo, restrito ao Tailscale e protegido por autenticação."
else
  echo "Atenção: retorno inesperado ($HTTP_CODE). Verifique: sudo journalctl -u ttyd -n 50" >&2
  exit 1
fi
