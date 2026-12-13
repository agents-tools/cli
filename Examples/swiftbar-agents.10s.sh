#!/bin/sh
# <xbar.title>Agents accounts</xbar.title>
export PATH="${PATH:+$PATH:}$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
agents="$(command -v agents)" || { echo 'Agents CLI not found'; exit 0; }
command -v jq >/dev/null || { echo 'Agents requires jq'; exit 0; }
status="$("$agents" credentials status --json)" || { echo 'Agents status failed'; exit 0; }
usage="$("$agents" usage --cached --json)" || { echo 'Agents usage failed'; exit 0; }

printf '%s\n' "$status" "$usage" | jq -sr --arg agents "$agents" '
  def action($params):
    " | bash=\($agents | @json) " +
    ($params | to_entries | map("param\(.key + 1)=\(.value)") | join(" ")) +
    " terminal=false refresh=true";
  def remaining:
    if .remainingPercent != null then "\(.remainingPercent * 10 | round / 10)%"
    elif .remainingAmount != null then "\(.remainingAmount) \(.remainingUnit // "")"
    else "—" end;
  def identity: [.domain, .provider, .profile] | join(":");
  if length != 2 or any(.[]; .schemaVersion != 1)
    or .[0].kind != "credentialStatus" or .[1].kind != "usage"
  then error("Unsupported schema") else . end
  | .[0] as $status
  | INDEX(.[1].profiles[]; identity) as $usage
  | $status.cli.profiles as $cli
  | "Agents · \($cli | map(select(.available)) | length)/\($cli | length) CLI ready",
    "---",
    (["app", "cli"][] as $domain
      | $status[$domain] | select(.supported != false)
      | ($domain | ascii_upcase),
        (if (.profiles | length) == 0 then "--No profiles" else empty end),
        (.profiles[] | .domain = $domain | $usage[identity] as $row
          | "--\(.provider) · \(.profile) · \(if .active then "active" elif .activeLease then "busy" elif .remainingCooldownSeconds > 0 then "cooling" elif .available then "available" else "unavailable" end)",
            (if ($row.quota | length) == 0 then "----Quota unknown" else
              ($row.quota[] | "----\(.label) · \(remaining) left · \(.freshness)\(if .disabled then " · disabled" else "" end)\(if .resetsAt then " · resets " + .resetsAt else "" end)") end),
            (if .remainingCooldownSeconds > 0 then
              "----Clear cooldown (\(.remainingCooldownSeconds)s)" + action(["credentials", "cli", "clear-cooldown", .provider, .profile])
             else empty end),
            (if .domain == "cli" and $row.capabilities.officialRefresh and .ready and (.activeLease | not) then
              "----Refresh quota" + action(["usage", "refresh", .provider, .profile])
             else empty end),
            (if .domain == "app" and .available and (.active | not) then
              "----Use login for app and bare CLI" + action(["credentials", "app", "use", .provider, .profile])
             else empty end)))
'
