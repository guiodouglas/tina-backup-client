#!/usr/bin/env bash
# Testes da detecção de backup em andamento e do pico de memória sem os horários de backup
# (decisão de 30/11/2026). Uso: bash testes/teste_memoria_backup.sh
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
RAIZ="$T/raiz"; mkdir -p "$RAIZ/tmp" "$T/bin"
. "$(cd "$(dirname "$0")/.." && pwd)/lib/comum.sh"
. "$(cd "$(dirname "$0")/.." && pwd)/lib/saude.sh"

FALHAS=0; TOTAL=0
confere() {  # descrição, obtido, esperado
  TOTAL=$((TOTAL + 1))
  if [ "$2" = "$3" ]; then echo "ok     $1"; else echo "FALHA  $1: obtido '$2', esperado '$3'"; FALHAS=$((FALHAS + 1)); fi
}
rodando() { if rotina_de_backup_rodando "$1"; then echo sim; else echo nao; fi; }

confere "dump do banco" "$(rodando '  120 /usr/bin/pg_dump -Fc crm')" sim
confere "script de rotina do servidor" "$(rodando '  60 /bin/bash /opt/dumps-biss/bi-bkp/exec-backup/executar_rotina_backup.sh diario')" sim
confere "envio dos dumps por FTP" "$(rodando '  60 /bin/sh /opt/dumps-suite/enviar_todos_backups_ftp.sh')" sim
confere "Pg_Backup (maiúsculas)" "$(rodando '  60 /bin/sh /home/clean-bi/Pg_Backup/run.sh')" sim
confere "mysqldump" "$(rodando '  60 mysqldump --all-databases')" sim
confere "processo com mais de 12 h não conta" "$(rodando '43200 /usr/bin/pg_dump crm')" nao
confere "o próprio backup-client não conta (vale a trava)" "$(rodando "  60 /bin/bash $RAIZ/scripts/monitor.sh")" nao
confere "leitura de log de backup não conta" "$(rodando '  5 tail -f /opt/dumps-suite/backup.log')" nao
confere "grep não conta" "$(rodando '  5 /bin/grep -i backup /etc/crontab')" nao
confere "processos comuns" "$(rodando $'  900 /usr/bin/java -jar /opt/biss/atco/biss.jar\n 50 nginx: worker process')" nao

confere "trava livre" "$(trava_do_backup_ocupada && echo sim || echo nao)" nao
( exec 9>"$RAIZ/tmp/backup.lock"; flock -n 9; sleep 3 ) & sleep 1
if grep -q . /proc/locks 2>/dev/null; then
  confere "trava ocupada pelo backup-client" "$(trava_do_backup_ocupada && echo sim || echo nao)" sim
else
  echo "pulado trava ocupada: /proc/locks vazio neste ambiente (rode no servidor)"
fi
wait

# Pico do dia: amostra das 20:10 (intervalo 20:00-20:10) cai no backup visto às 20:05.
cat > "$T/bin/sar" <<'S'
#!/bin/sh
cat <<'X'
Linux 5.4.0 (srv)  2026-11-30  _x86_64_  (4 CPU)

00:00:00 kbmemfree kbavail kbmemused %memused kbbuffers
19:50:00 1 1 1 70.00 1
20:00:00 1 1 1 72.00 1
20:10:00 1 1 1 99.00 1
20:20:00 1 1 1 97.00 1
20:30:00 1 1 1 80.00 1
X
S
chmod +x "$T/bin/sar"; PATH="$T/bin:$PATH"
seg() { date -d "1970-01-01 $1 UTC" +%s; }
confere "pico sem backup" "$(sar_media_pico -r %memused | awk '{print $2, $4}')" "99.00 20:10:00"
confere "pico sem os horários de backup" \
  "$(sar_media_pico -r %memused nao 99:99:99 "$(seg 20:05:00) $(seg 20:10:00)" | awk '{print $2, $4}')" "80.00 20:30:00"
confere "backup curto às 20:12 também tira a amostra das 20:20" \
  "$(sar_media_pico -r %memused nao 99:99:99 "$(seg 20:12:00)" | awk '{print $2, $4}')" "80.00 20:30:00"
printf '%s 20:05:00\n%s 20:10:00\n%s 03:00:00\n' "$(date +%F)" "$(date +%F)" "$(date -d yesterday +%F)" > "$MARCAS_BACKUP"
confere "marcas de hoje" "$(marcas_de_backup_hoje)" "72300 72600 "

echo "total: $TOTAL, falhas: $FALHAS"; [ "$FALHAS" -eq 0 ]
