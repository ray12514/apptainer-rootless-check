# shellcheck shell=bash
pack_python() {
    local dest=$1
    command -v python3 || die "Load CPython 3.10+ or use a trusted Python SIF."
    python3 -I -S "$ROOT/src/pack_python.py" "$dest"
}

select_ca() {
    local path
    if [[ -z ${CA_BUNDLE:-} ]]; then
        for path in /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/ca-bundle.pem \
                    /var/lib/ca-certificates/ca-bundle.pem /etc/ssl/certs/ca-certificates.crt; do
            if [[ -s $path ]]; then CA_BUNDLE=$path; break; fi
        done
    fi
    [[ ${CA_BUNDLE:-} == /* && -f $CA_BUNDLE && -r $CA_BUNDLE ]] || die "Set CA_BUNDLE to an absolute, readable PEM bundle."
    CA_BUNDLE=$(readlink -f "$CA_BUNDLE")
    [[ $CA_BUNDLE != *[,:]* ]] || die "The CA bind source cannot contain commas or colons."
    grep -q '^-----BEGIN CERTIFICATE-----' "$CA_BUNDLE" || die "No PEM certificate in CA_BUNDLE."
    if grep -q 'PRIVATE KEY' "$CA_BUNDLE"; then die "Provide public CA certificates only."; fi
    printf 'CA bundle SHA-256 %s\n' "$(digest "$CA_BUNDLE")"
}

prepare_python() {
    local action=$1 dir=$2
    select_ca
    verify "$ROOT/dist/$PIP_WHEEL" "$PIP_SHA"
    cp "$ROOT/dist/$PIP_WHEEL" "$dir/"
    if [[ $action == python ]]; then
        verify "$ROOT/dist/$IDNA_WHEEL" "$IDNA_SHA"
        cp "$ROOT/dist/$IDNA_WHEEL" "$dir/"
    fi
    cp "$ROOT/src/python_check.py" "$dir/"
    printf '%s\n' "$PIP_WHEEL" "$IDNA_URL" "$IDNA_SHA" > "$dir/lock"
    touch "$dir/ca.pem"
}
