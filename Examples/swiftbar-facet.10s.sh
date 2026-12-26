#!/bin/sh
# <xbar.title>Facet accounts</xbar.title>
export PATH="${PATH:+$PATH:}$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
facet="$(command -v facet)" || { echo 'Facet CLI not found'; exit 0; }
command -v jq >/dev/null || { echo 'Facet requires jq'; exit 0; }
status="$("$facet" credentials status --json)" || { echo 'Facet status failed'; exit 0; }
usage="$("$facet" usage --cached --json)" || { echo 'Facet usage failed'; exit 0; }

printf '%s\n' "$status" "$usage" | jq -sr --arg facet "$facet" '
  def action($params):
    " | bash=\($facet | @json) " +
    ($params | to_entries | map("param\(.key + 1)=\(.value)") | join(" ")) +
    " terminal=false refresh=true";
  def remaining:
    if .remainingPercent != null then "\(.remainingPercent * 10 | round / 10)%"
    elif .remainingAmount != null then "\(.remainingAmount) \(.remainingUnit // "")"
    else "—" end;
  def identity: [.domain, .provider, .profile] | join(":");
  def statusLabel:
    if .active then "active"
    elif .leaseMode == "exclusive" then "locked"
    elif (.remainingCooldownSeconds // 0) > 0 then "cooldown"
    elif .leaseMode == "shared" then "active (\(.activeSessionCount))"
    elif .available then "available"
    else "unavailable" end;
  if length != 2 or any(.[]; .schemaVersion != 1)
    or .[0].kind != "credentialStatus" or .[1].kind != "usage"
  then error("Unsupported schema") else . end
  | .[0] as $status
  | INDEX(.[1].profiles[]; identity) as $usage
  | $status.cli.profiles as $cli
  | "Facet · \($cli | map(select(.available)) | length)/\($cli | length) CLI ready",
    "---",
    (["app", "cli"][] as $domain
      | $status[$domain] | select(.supported != false)
      | ($domain | ascii_upcase),
        (if (.profiles | length) == 0 then "--No profiles" else empty end),
        (.profiles[] | .domain = $domain | $usage[identity] as $row
          | "--\(.provider) · \(.profile) · \(statusLabel)",
            (if ($row.quota | length) == 0 then "----Quota unknown" else
              ($row.quota[] | "----\(.label) · \(remaining) left · \(.freshness)\(if .disabled then " · disabled" else "" end)\(if .resetsAt then " · resets " + .resetsAt else "" end)") end),
            (if .domain == "cli" and $row.capabilities.officialRefresh and .available then
              "----Refresh quota" + action(["usage", .provider, "--domain", "cli", "--profile", .profile, "--latest"])
             else empty end),
            (if .domain == "app" and .available and (.active | not) then
              "----Use login for app and bare CLI" + action(["credentials", "app", "use", .provider, .profile])
             else empty end)))
'
