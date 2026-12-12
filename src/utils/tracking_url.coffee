# Link to the issue behind an investigated test, built the same way as the UI (System setting issue_tracking.url
# plus the ticket number). Pure helpers, no database access.

# Base URL as the UI shows it: https:// added when missing, one trailing slash. '' when no URL is configured.
normalizeBase = (url) ->
  base = String(url or '').trim()
  if base is '' then return ''
  unless /^https?:\/\//i.test(base) then base = 'https://' + base
  if base.endsWith('/') then base else base + '/'

# Some trackers need a path segment between the host and the ticket; GitHub, GitLab and others keep the full base path
withTrackerPath = (base) ->
  if base.includes('atlassian.net') and not base.includes('/browse/') then base.replace(/\/$/, '') + '/browse/'
  else if base.includes('linear.app') and not base.includes('/issue/') then base.replace(/\/$/, '') + '/issue/'
  else if base.includes('youtrack') and not base.includes('/issue/') then base.replace(/\/$/, '') + '/issue/'
  else base

# Ticket number of an investigated test (tracking.track_number), '' when there is none
trackNumber = (tracking) ->
  n = tracking?.track_number
  if n? then String(n).trim() else ''

# Full link, or null when the ticket number or the tracker URL is missing
trackingUrl = (issueTrackingUrl, tracking) ->
  ticket = trackNumber(tracking)
  # the ticket was saved as a full link: it already is the link
  if /^https?:\/\//i.test(ticket) then return ticket
  base = normalizeBase(issueTrackingUrl)
  if ticket is '' or base is '' then return null
  withTrackerPath(base) + ticket

module.exports = { normalizeBase, trackNumber, trackingUrl }
