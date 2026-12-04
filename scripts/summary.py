#!/usr/bin/env python3
"""Take the Professional Summary out of a resume payload.

    summary.py <payload.json> <payload-out.json> <summary-out.tex>

career-ops's LaTeX template has no summary block (its HTML templates do), and
its builder drops a "summary" key with a warning. So the summary is lifted out
here: <payload-out.json> is the payload without it, for the builder, and
<summary-out.tex> is the section to put above the first section of the built
file. <summary-out.tex> is left empty when the payload has no summary.
"""
import json
import sys

ESCAPES = {
    "\\": r"\textbackslash{}", "&": r"\&", "%": r"\%", "$": r"\$", "#": r"\#",
    "_": r"\_", "{": r"\{", "}": r"\}", "~": r"\textasciitilde{}", "^": r"\textasciicircum{}",
}


def main(src, payload_out, tex_out):
    with open(src) as f:
        payload = json.load(f)
    summary = payload.pop("summary", "") if isinstance(payload, dict) else ""
    summary = " ".join(summary.split()) if isinstance(summary, str) else ""
    with open(payload_out, "w") as f:
        json.dump(payload, f, ensure_ascii=False, indent=2)
    with open(tex_out, "w") as f:
        if summary:
            body = "".join(ESCAPES.get(c, c) for c in summary)
            f.write("%%%%%%%%%%%%%%%%%%%%%%  Professional Summary (resume-toolkit)  %%%%%%%%%%%%%%%%%%%%%%\n"
                    "\\section{Professional Summary}\n"
                    f"  {{\\small {body}}}\n\n")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
