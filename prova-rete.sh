# Solo per la prova su GitHub: con una partita aperta controlla pagina e collegamento.
U=127.0.0.1:47811
N=$(curl -s -m 10 "http://$U/" | wc -c | tr -d ' ')
[ "$N" -gt 1000000 ] && echo "PAGINA OK $N" || echo "ERRORE pagina $N"
F=$(mktemp)
curl -s -i -N -m 4 --http1.1 -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' "http://$U/ws?stanza=no" > "$F"
# la risposta contiene byte che non sono testo: si legge come dati grezzi
export LC_ALL=C
if grep -aq 's3pPLMBiTxaQ9kYGzzhZRbK+xOo=' "$F" && grep -aq '"codice"' "$F"; then echo 'COLLEGAMENTO OK'; else echo 'ERRORE collegamento'; od -c "$F" | head -30; fi
