#!/bin/bash
# Genera le cache dei PDF per la ricerca disegni (gira su srv03, Task Scheduler DSM).
#
# Scrittura atomica su file temporaneo: con la redirezione diretta la cache restava
# troncata per tutta la durata della scansione, e chi la leggeva in quella finestra
# si ritrovava un indice vuoto.
#
# Elaborati_Tecnici (dal 2026-12-04): la produzione deve trovare le commesse dell'anno
# corrente e del precedente, non quelle vecchie. L'anno della commessa sta nel percorso
# (STRUTTURE/2025/25-ST-27/<commessa>/PDF/...): si scandiscono solo le cartelle anno
# >= anno corrente - 1. Prima il filtro era sulla data di modifica del file (ultimi 365
# giorni), che a dicembre aveva gia' fatto sparire quasi tutte le commesse dell'anno
# prima, e nascondeva i file copiati da Windows con la loro data originale.

set -u

PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PATH

# Solo i PDF che stanno in una cartella il cui nome contiene "pdf" (case-insensitive):
# e' lo stesso criterio delle altre due fonti dell'applicazione.
PDF_DIR_RE='/[^/]*pdf[^/]*/'

EXCLUDES=(-E '#snapshot' -E '@eaDir' -E '#recycle')

# Commesse annullate o sospese: in produzione non servono
ET_EXCLUDES=("${EXCLUDES[@]}" -E 'ANNULLATI_SOSPESI')

FAILED=0
ERRORS=()

# Notifica degli errori nel gruppo Telegram "Ufficio Servizi Digitali" (bot NuovoProForgeBot,
# lo stesso di dedup e blackout). Credenziali TG_TOKEN e TG_CHAT in un file mode 600 fuori
# dal repo; se manca, lo script va avanti senza notificare.
TG_ENV=/volume1/homes/admin/.telegram.env

err() {
    echo "$*" >&2
    ERRORS+=("$*")
    FAILED=1
}

notify_errors() {
    [ "${#ERRORS[@]}" -eq 0 ] && return 0
    [ -r "$TG_ENV" ] || { echo "telegram: $TG_ENV assente, nessuna notifica" >&2; return 0; }
    local TG_TOKEN="" TG_CHAT=""
    # shellcheck disable=SC1090
    . "$TG_ENV"
    local text
    text="⚠️ Ricerca disegni — cache PDF su $(hostname)"$'\n'"$(date '+%Y-%m-%d %H:%M')"$'\n'
    text+="$(printf -- '- %s\n' "${ERRORS[@]}")"$'\n'
    text+="Ricerca disegni (web app e postazioni) usa la cache precedente finche' non si corregge."
    if curl -fsS -m 20 "https://api.telegram.org/bot${TG_TOKEN}/sendMessage" \
            --data-urlencode "chat_id=${TG_CHAT}" --data-urlencode "text=${text}" >/dev/null; then
        echo "telegram: errori notificati" >&2
    else
        echo "telegram: invio fallito" >&2
    fi
}

# Scrive la cache di una share: $1 = percorso share, $2.. = comando che stampa
# l'elenco dei PDF (percorsi relativi alla share), eseguito dentro la share.
build_cache() {
    local share="$1"; shift
    local out="$share/.pdf_cache.txt"
    local tmp="$out.tmp"

    if [ ! -d "$share" ]; then
        err "share assente: $share"
        return 1
    fi

    cd "$share" || { err "share non accessibile: $share"; return 1; }

    if ! "$@" > "$tmp"; then
        err "scansione fallita, cache precedente conservata: $share"
        rm -f "$tmp"
        return 1
    fi

    # Una cache vuota nasconderebbe l'intera share: meglio tenere la precedente
    if [ ! -s "$tmp" ]; then
        err "scansione vuota, cache precedente conservata: $share"
        rm -f "$tmp"
        return 1
    fi

    local old_n=0 new_n
    [ -f "$out" ] && old_n=$(wc -l < "$out")
    new_n=$(wc -l < "$tmp")

    if ! { chmod 666 "$tmp" 2>/dev/null; mv -f "$tmp" "$out"; }; then
        err "impossibile scrivere la cache: $out"
        rm -f "$tmp"
        return 1
    fi
    echo "$new_n PDF in $share"

    # Un crollo improvviso (share montata a meta', cartelle spostate) va guardato, ma la
    # cache si aggiorna lo stesso: puo' anche essere un cambio voluto
    if [ "$old_n" -gt 0 ] && [ "$new_n" -lt $(( old_n / 2 )) ]; then
        err "PDF dimezzati in $share: da $old_n a $new_n, controllare"
    fi
}

# Elaborati tecnici correnti, eseguito dentro la share
scan_elaborati_tecnici() {
    local from=$(( $(date +%Y) - 1 ))
    local years=()
    local d

    # Cartelle anno (STRUTTURE/2025/, CABINE/CT/2026/ ...) dall'anno scorso in poi,
    # anche future (le commesse dell'anno prossimo si aprono gia' a fine anno)
    while IFS= read -r d; do
        [ "$(basename "$d")" -ge "$from" ] && years+=("$d")
    done < <(fd -t d --max-depth 4 '^20[0-9]{2}$' "${ET_EXCLUDES[@]}" 2>/dev/null)

    if [ "${#years[@]}" -eq 0 ]; then
        echo "nessuna cartella anno >= $from" >&2
        return 1
    fi

    # 1) commesse recenti: tutti i PDF, senza filtro data. Con i path espliciti
    #    l'output e' gia' relativo alla share (niente --strip-cwd-prefix, che
    #    rifiuta di convivere con un argomento path)
    fd -t f -e pdf -i --full-path "${ET_EXCLUDES[@]}" \
        "$PDF_DIR_RE" "${years[@]}" 2>/dev/null || return 1

    # 2) cartelle senza anno (campioni, campionature...): come prima, solo i PDF
    #    modificati nell'ultimo anno. Escludere le cartelle anno ne salta anche
    #    la scansione: le commesse vecchie non vengono piu' lette
    fd -t f -e pdf -i --full-path "$PDF_DIR_RE" --strip-cwd-prefix --changed-within 1y \
        "${ET_EXCLUDES[@]}" -E '20[0-9][0-9]' 2>/dev/null
}

scan_old() {
    # Nessun path esplicito: fd usa la cwd, ed e' l'unico modo di avere --strip-cwd-prefix
    fd -t f -e pdf -i --full-path "$PDF_DIR_RE" --strip-cwd-prefix "${EXCLUDES[@]}" 2>/dev/null
}

build_cache /volume1/Elaborati_Tecnici scan_elaborati_tecnici

# Archivio storico: nessun filtro data. Non viene piu' modificato (0 file cambiati
# nell'ultimo anno al 2026-12-04), quindi basta rileggerlo la domenica, o prima se la
# cache manca o ha piu' di 7 giorni (domenica saltata). Erano ~4 minuti di I/O al giorno.
OLD_CACHE=/volume1/Elaborati_Tecnici_OLD/.pdf_cache.txt
if [ "$(date +%u)" -eq 7 ] || [ "${FORCE_OLD:-0}" = 1 ] || [ ! -s "$OLD_CACHE" ] \
        || [ -n "$(find "$OLD_CACHE" -mtime +6 2>/dev/null)" ]; then
    build_cache /volume1/Elaborati_Tecnici_OLD scan_old
else
    echo "archivio storico: cache del $(date -r "$OLD_CACHE" '+%Y-%m-%d'), si rilegge la domenica"
fi

notify_errors

# Esito dell'attivita' DSM: errore se una qualsiasi share e' fallita, non solo l'ultima
exit "$FAILED"
