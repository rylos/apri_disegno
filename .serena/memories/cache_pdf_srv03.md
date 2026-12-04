# Generazione delle cache .pdf_cache.txt su srv03 (2026-08-06)

`update_pdf_cache.sh` gira su **srv03** (Synology, `ssh -p 2222 admin@srv03`, utente `admin`,
**niente sudo**) e produce le cache lette da CLI e web app.

## Come e' schedulato
Task Scheduler DSM, voce `id=32` in `/etc/crontab` → **06:00 ogni giorno** (la cache risulta
scritta alle 06:03). Lo script vive in `/volume1/homes/admin/update_pdf_cache.sh`, copia del
file nel repo; backup delle versioni precedenti in `update_pdf_cache.sh.bak-20260806` e
`update_pdf_cache.sh.bak-20261204` (vecchio filtro mtime di 1 anno).

Verificato il 2026-12-04 (`SYNO.Core.TaskScheduler get v3 id=32`): attività "PDF cache Elaborati_Tecnici",
owner `admin`, script `/var/services/homes/admin/update_pdf_cache.sh` (= `/volume1/homes/admin/...`),
notifiche mail spente. Storico: exit 0 ogni giorno, ~5 minuti (quasi tutti per l'archivio OLD).
`method=run v2` con `real_owner` admin risponde **errore 4803**: per un'esecuzione manuale lanciare
lo script via ssh come admin (stesso utente dell'attività).

## Cosa genera
| share | filtro | voci |
|---|---|---|
| `/volume1/Elaborati_Tecnici` | commesse con **anno nel percorso >= anno corrente - 1**; cartelle senza anno: `--changed-within 1y`; escluso `ANNULLATI_SOSPESI` | 47.290 (5 MB) al 2026-12-04 |
| `/volume1/Elaborati_Tecnici_OLD` | nessuno (e' un archivio) | 558.013 (60,4 MB) |

Criterio comune: PDF che stanno in una cartella il cui **nome contiene "pdf"** (case-insensitive),
esclusi `#snapshot`, `@eaDir`, `#recycle`.

## Criterio Elaborati_Tecnici (scelto da Marco il 2026-12-04, opzione "A")
La struttura e' `<famiglia>[/<sotto>]/<ANNO>/<YY-XX-SETT>/<commessa>/PDF/` (es.
`STRUTTURE/2025/25-ST-27/...`, `CABINE/CT/2026/...`). La produzione deve trovare le commesse
dell'anno corrente e del precedente, non quelle vecchie: lo script trova le cartelle anno
(`fd -t d --max-depth 4 '^20[0-9]{2}$'`) e scandisce solo quelle >= anno-1 (anche future: a fine
anno esistono gia' le cartelle dell'anno dopo), senza filtro data. Le cartelle senza anno
(campioni ELEVANCE, CAMPIONATURA, miniFLEX...) tengono il vecchio filtro mtime di 1 anno, e
`-E '20[0-9][0-9]'` ne salta le cartelle anno: le commesse vecchie non vengono piu' lette.
La finestra scorre da sola il 1° gennaio.

**Perche' non il vecchio `--changed-within 1y`**: filtrava sulla data di modifica del file. A
dicembre 2026 aveva gia' nascosto quasi tutte le commesse 2025 (in cache c'erano in pratica solo
le 2026), e un PDF copiato da Windows conserva la data originale, quindi un disegno caricato oggi
poteva restare invisibile. Su 205.559 PDF in cartelle PDF ne erano cercabili 21.851.
Le commesse 2016–2023 (~160.000 PDF) restano escluse come prima: non stanno nemmeno nell'archivio OLD.

## Archivio OLD solo la domenica (dal 2026-12-04)
Rilettura di `Elaborati_Tecnici_OLD` solo la domenica, oppure se la cache manca o ha piu' di 7
giorni, oppure con `FORCE_OLD=1`: nessun file modificato nell'ultimo anno, ed erano ~4 minuti
di I/O ogni mattina.

## Notifica errori su Telegram (dal 2026-12-04)
Ogni errore (share assente, scansione fallita o vuota, cache non scrivibile, numero di PDF
dimezzato rispetto alla cache precedente) va in `ERRORS`; a fine run `notify_errors` manda un solo
messaggio nel gruppo **Ufficio Servizi Digitali** (bot NuovoProForgeBot, come dedup e blackout).
Senza errori non arriva niente. Credenziali in `/volume1/homes/admin/.telegram.env` (mode 600,
owner admin, solo `TG_TOKEN`/`TG_CHAT` presi da `~/.config/blackout-shutdown.env` di pc-work);
se il file manca lo script va avanti senza notificare. Provato il 2026-12-04 con una share
inesistente: messaggio consegnato. Con i PDF dimezzati la cache si aggiorna comunque (puo'
essere un cambio voluto): la notifica serve a guardarci.

Tempi (2026-12-04, cache calda): scansione Elaborati_Tecnici **2 s** (prima 6 s calda / 72 s fredda),
script completo 19 s. Lo script esce con errore se **una qualsiasi** share fallisce (prima contava
solo l'ultima).

Dopo un cambio della cache la web app la rilegge solo alla scadenza dell'indice (8 h dall'ultima
costruzione). Per forzarla: `docker exec apri_disegno_web rm -f /tmp/apri_disegno_index.json &&
docker restart apri_disegno_web` (senza il rm il riavvio ricarica l'indice salvato, ancora "fresco").

## Riscrittura del 2026-08-06 — cosa e' cambiato e perche'
1. **Una sola invocazione di fd per share**. Prima lo script lanciava `fd` **una volta per ogni
   cartella PDF trovata** (5.734 processi su Elaborati_Tecnici). Misurato a cache di filesystem
   calda e ripetuto: **62 s → 6 s**, con user+sys da 65 s a 18 s. A cache fredda il guadagno e'
   molto minore (81 s → 72 s) perche' li' domina l'I/O sui metadati: **non aspettarsi 10× in
   produzione alle 06:00**, il guadagno vero e' sul carico CPU.
   L'output e' stato verificato **identico riga per riga** a quello del vecchio metodo.
2. **Scrittura atomica** su `.tmp` + `mv`. Prima la redirezione `>` troncava `.pdf_cache.txt`
   all'avvio: per tutta la scansione (oltre un minuto) chi leggeva la cache trovava un file
   parziale o vuoto, e la web app se ne sarebbe portata dietro un indice vuoto per 8 ore.
3. **Cache vuota = si tiene la precedente**: una scansione fallita non deve cancellare la share
   dai risultati.
4. `PATH` esplicito nello script: `fd` sta in `/usr/local/bin/fd` (pacchetto SynoCli) e **non e'
   nel PATH di una ssh non interattiva**, anche se lo e' per cron.

## Trappole di fd (versione 10.3.0 su srv03)
- `--strip-cwd-prefix` **rifiuta di convivere con un argomento path**: va omesso il `.` finale e
  lasciato che fd usi la cwd. Senza, l'output ha il prefisso `./` e non combacia col vecchio.
- Il pattern `--full-path '/[^/]*pdf[^/]*/'` riproduce la semantica del vecchio `fd -t d -i pdf`
  (segmento di directory che *contiene* "pdf", non che si chiama esattamente "PDF").

## Trasferire file su srv03
**scp non funziona** (SFTP disabilitato su DSM): usare `ssh -p 2222 admin@srv03 'cat > dest' < file`.

Vedi anche `mem:web_app`, `mem:project_overview`.
