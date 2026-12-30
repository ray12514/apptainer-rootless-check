"""Standalone print view of fleet.py's two reports. No scripts or remote resources."""
from datetime import datetime, timezone
from html import escape
import re


CSS = """
*{box-sizing:border-box}
body{margin:0;background:#eaf0f2;color:#162f42;font:16px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Arial,sans-serif}
main{max-width:1240px;margin:2rem auto;background:white;padding:3.8%;border-top:7px solid #087669}
header,footer,nav{display:flex;align-items:center;flex-wrap:wrap;gap:1rem;font-size:.84em}
header,footer{justify-content:space-between;color:#486173}
header strong,.label{color:#00695c;font-size:.95em;text-transform:uppercase;letter-spacing:.1em;font-weight:700}
nav{padding:.8rem 0;border-block:1px solid #c1d0d6;margin-top:1.4rem}
a{color:#005867;text-underline-offset:.22em}
h1{font:normal clamp(2rem,4vw,3.1rem)/1.1 Georgia,serif;letter-spacing:-.025em;margin:.5em 0}
h2{margin:1.6em 0 .5em;font-size:1.4em;line-height:1.2}
h3{margin:1.25em 0 .2em;font-size:1.06em}
p,ul{margin:.6em 0;max-width:98ch}
ul{padding-left:1.4em}
li{margin:.24em 0}
p,li,h3,td{overflow-wrap:anywhere}
.metrics{margin:1.1rem 0;display:grid;grid-template-columns:repeat(3,1fr);gap:1rem}
.metric{padding:.8rem 1rem;border-top:2px solid #087669;background:#f0f6f6;font-weight:600}
.metric strong{display:block;font:normal 2.1em/1.15 Georgia,serif;font-variant-numeric:tabular-nums}
.metric small{font:normal .52em Arial,sans-serif;color:#486173}
.callout{padding:.8em 1em;border-left:4px solid #087669;background:#eef8f5;margin:1em 0}
.callout.pending{border-color:#a25b07;background:#fff7e8}
.scroll{overflow-x:auto;margin-bottom:1rem}
table{width:100%;border-collapse:collapse;font-size:.88em;line-height:1.35;font-variant-numeric:tabular-nums}
td,th{text-align:left;vertical-align:top;border-bottom:1px solid #cfdbdf;padding:.62em .52em}
th{background:#18384a;color:white;font-weight:600;vertical-align:bottom}
td:first-child{font-weight:600}
tbody tr:nth-child(even){background:#f3f6f8}
code{font:normal .94em/1.4 ui-monospace,Consolas,monospace;word-break:break-all}
.badge{display:inline-block;padding:.12em .44em;border-radius:.26em;font-weight:bold;font-size:.9em}
.good{color:#00604b;background:#dff4eb}
.bad{color:#911c23;background:#ffe5e4}
.watch{color:#854300;background:#fff0ce}
.idle{color:#405565;background:#e4ecf2}
#history{border-top:3px solid #18384a;margin-top:3em;padding-top:1.4em}
footer{margin-top:2em;padding-top:1em;border-top:1px solid #c1d0d6}
@media screen and (max-width:860px){
 main{margin:0;padding:1rem}
 table{min-width:52rem}
 .metrics{gap:.5rem}
 .metric{padding:.6rem;font-size:.8rem}
}
@page{size:landscape;margin:13mm 12mm}
@media print{
 body{background:white;font-size:10pt;line-height:1.35}
 main{margin:0;padding:0;border:none;max-width:none}
 nav,footer a{display:none}
 #history{margin-top:1.5em;padding-top:.9em;break-inside:avoid;break-after:avoid}
 h1{font-size:24pt}
 h2{font-size:14pt;margin:1em 0 .45em}
 h1,h2,h3,header,.label{break-after:avoid}
 thead{display:table-header-group}
 tr,li,.metrics,.callout{break-inside:avoid}
 p,ul{max-width:none;orphans:3;widows:3}
 .scroll{overflow:visible;margin-bottom:.6em}
 table{font-size:8.4pt}
 td,th{padding:.45em .38em;overflow-wrap:anywhere}
 th{color:#18384a;background:#eef4f6;border-top:1px solid #18384a}
 .badge{padding:0}
 .metric{padding:.4em .65em}
 .metrics,.callout{margin:.7em 0}
}
"""

STATUS = {word: style for style, words in (
    ("good", ("PASS", "MATCH", "OK", "Linked")),
    ("bad", ("FAIL", "BOTH FAIL", "ERROR", "SUBMISSION ERROR")),
    ("watch", ("DIFFER", "MIXED", "BLOCKED", "TIE", "UTC tie", "REVIEW", "TIMEOUT",
               "PARTIAL", "STALE", "INTERRUPTED", "Historical only", "Unlinked")),
    ("idle", ("OPEN", "PENDING", "SUBMITTED", "RUNNING", "NO RESULT", "NO SCHEDULER",
              "EMPTY", "UNTESTED", "NOT REQUESTED", "No baseline", "Older baseline")))
    for word in words}


def cell(value):
    if re.fullmatch("[a-f0-9]{12,64}", value):
        return "<code>" + value + "</code>"
    if value in STATUS:
        return '<span class="badge {}">{}</span>'.format(STATUS[value], escape(value))
    return escape(value)


def inline(line):
    # Only the kit's fixed markup is recognized. Source labels remain readable offline.
    line = re.sub(r"\[([^\]]+)\]\(https://[^)]+\)", r"\1", escape(line))
    line = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", line)
    return re.sub(r"`([^`]+)`", r"<code>\1</code>", line)


def blocks(markdown):
    """Format the limited headings, tables and lists emitted by fleet.py."""
    lines = iter(markdown.splitlines())
    for line in lines:
        if not line or line.startswith(("# ", "[Technical evidence")):
            continue
        if line.startswith("| "):
            heads = line[2:-2].split(" | ")
            yield '<div class="scroll"><table><thead><tr>'
            yield "".join('<th scope="col">{}</th>'.format(escape(h)) for h in heads)
            yield "</tr></thead><tbody>"
            next(lines)  # Table divider
            for row in lines:
                if not row:
                    break
                values = row[2:-2].split(" | ")
                yield "<tr>" + "".join("<td>" + cell(v) + "</td>" for v in values) + "</tr>"
            yield "</tbody></table></div>"
        elif line.startswith("- "):
            yield "<ul><li>" + inline(line[2:]) + "</li>"
            for item in lines:
                if not item:
                    break
                yield "<li>" + inline(item[2:]) + "</li>"
            yield "</ul>"
        elif line.startswith("### "):
            yield "<h3>" + inline(line[4:]) + "</h3>"
        elif line.startswith("## "):
            title = line[3:]
            anchor = {"One image across sites": ' id="workloads"',
                      "Application evidence": ' id="applications"'}.get(title, "")
            yield "<h2{}>{}</h2>".format(anchor, inline(title))
        else:
            yield "<p>" + inline(line) + "</p>"


def overview(snapshot):
    total, current, reach = snapshot["sites"], snapshot["current"], snapshot["reach"]
    if not total:
        yield "<p>No login or application records are available. Check the run history below.</p>"
        return
    unit = "site" if total == 1 else "sites"
    yield ("<p>Current login records cover <strong>{} of {} {}</strong>. Each count below includes "
           "only sites where the runtime passed every image in that comparison.</p>").format(len(current), total, unit)
    yield '<div class="metrics">'
    for key, title in (("system", "Installed system"), ("rpm", "Package (RPM)"), ("build", "Private build")):
        passed = sum(all(i[key]["result"] == "PASS" for i in r["images"]) for r in current)
        yield '<div class="metric">{}<strong>{} <small>of {} {}</small></strong></div>'.format(title, passed, total, unit)
    yield "</div>"
    if reach >= 2:
        yield ('<div class="callout"><strong>Cross-site evidence on {} of {} sites.</strong> '
               'At least one unchanged application image passed Python installation and both MPI placements '
               'with the same test and runtime role on those sites.</div>').format(reach, total)
    else:
        yield ('<div class="callout pending"><strong>Cross-site testing remains open.</strong> '
               'Use the same application image, test version and runtime role on two or more sites. '
               'Confirm offline Python installation and MPI on one and two nodes.</div>')
    if snapshot.get("stack_count"):
        yield ("<p><strong>Host Cray MPICH and libfabric</strong> matched both ranks in "
               "{} of {} current MPI tests. These counts measure library selection. Transport remains a separate test.</p>").format(
                   snapshot["host_cray"], snapshot["stack_count"])
    if snapshot.get("crypto_count"):
        yield ("<p><strong>FIPS checks</strong> across {} current application tests. The separate Go control "
               "passed inside the image in {}. Python reported both FIPS defaults on in {} and at least one "
               "off in {}. Other readings are mixed or incomplete.</p>").format(
                   snapshot["crypto_count"], snapshot["go_in_image"], snapshot["python_on"], snapshot["python_off"])


def document(snapshot, summary, report):
    now = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    return "\n".join([
        '<!doctype html><html lang="en"><head><meta charset="utf-8">',
        '<meta name="viewport" content="width=device-width,initial-scale=1">',
        """<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'">""",
        '<title>Apptainer fleet report</title><style>', CSS, '</style></head><body><main id="overview">',
        '<header><strong>Apptainer / Fleet report</strong><span>Prepared {}</span></header>'.format(now),
        '<h1>Can one Apptainer workflow serve the fleet?</h1>',
        *overview(snapshot),
        '<nav aria-label="Sections"><a href="#workloads">Cross-site tests</a>'
        '<a href="#history">Login history</a><a href="#applications">Application evidence</a></nav>',
        *blocks(summary),
        '<div id="history"><span class="label">Technical evidence</span>'
        '<h1>Login history</h1></div>',
        '<p>These totals include earlier trials and repeated comparisons. Refer to the opening table for the latest result at each site.</p>',
        *blocks(report),
        '<footer><strong>Apptainer / Fleet report</strong><a href="#overview">Back to overview</a></footer>',
        '</main></body></html>', ''])
