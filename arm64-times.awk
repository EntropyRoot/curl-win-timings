# Summarize curl's -rf output, keeping the HTTP set fixed in all three runs.
NR == FNR {
  if ($1 == "http" || $1 == "ftp")
    for (i = 2; i <= NF; i++)
      group[$i + 0] = $1
  next
}
/^Test server starting and verification time per test/ { phase = "server" }
/^Test definition reading and preparation time per test/ { phase = "prep" }
/^Test tool execution time per test/ { phase = "tool" }
/^Test server logs lock removal time per test/ { phase = "post" }
/^Test results verification time per test/ { phase = "verify" }
/^Total time per test/ { phase = "total" }
phase && NF == 2 && $1 ~ /^-?[0-9]+\.[0-9]+$/ && $2 ~ /^[0-9]+$/ {
  g = group[$2 + 0]
  if (g) {
    secs[g,phase] += $1
    seen[g,phase]++
  }
}
END {
  split("server prep tool post verify total", fields, " ")
  split("http ftp", groups, " ")
  for (j = 1; j <= 2; j++) {
    g = groups[j]
    n = g == "http" ? 984 : (mode == "http" ? 0 : 244)
    printf "%s %d", g, seen[g,"total"]
    for (i = 1; i <= 6; i++) {
      k = fields[i]
      if (seen[g,k] + 0 != n)
        bad = 1
      printf " %s=%.3f", k, secs[g,k]
    }
    print ""
  }
  exit bad
}
