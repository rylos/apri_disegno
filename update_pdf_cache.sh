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

# Scrive la cache di una share: $1 = percorso share, $2.. = comando che stampa
# l'elenco dei PDF (percorsi relativi alla share), eseguito dentro la share.
build_cache() {
    local share="$1"; shift
    local out="$share/.pdf_cache.txt"
    local tmp="$out.tmp"

    if [ ! -d "$share" ]; then
        echo "share assente, salto: $share" >&2
        FAILED=1
        return 1
    fi

    cd "$share" || { FAILED=1; return 1; }

    if ! "$@" > "$tmp"; then
        echo "scansione fallita: $share" >&2
        rm -f "$tmp"
        FAILED=1
        return 1
    fi

    # Una cache vuota nasconderebbe l'intera share: meglio tenere la precedente
    if [ ! -s "$tmp" ]; then
        echo "scansione vuota, cache precedente conservata: $share" >&2
        rm -f "$tmp"
        FAILED=1
        return 1
    fi

    chmod 666 "$tmp" 2>/dev/null
    mv -f "$tmp" "$out"
    echo "$(wc -l < "$out") PDF in $share"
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

# Archivio storico: nessun filtro data, per definizione non viene piu' modificato
build_cache /volume1/Elaborati_Tecnici_OLD scan_old

# Esito dell'attivita' DSM: errore se una qualsiasi share e' fallita, non solo l'ultima
exit "$FAILED"
