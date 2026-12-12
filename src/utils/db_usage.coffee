# How full the database is, for the Data Management page, its warning banner and data retention.
#
# Usage is the LOGICAL data size, not the file size: collStats `size` (the sum of the document sizes) plus
# `totalIndexSize`, of builds and tests. Deleting documents lowers `size` at once, while `storageSize` (the file)
# often stays flat, so a job that watched the file size would never see its progress. The quota
# (db_storage_limit_mb) is therefore a data-size number; the ratio and the suggestion below translate a disk size.
# Pure: the route reads, this counts. A plugin copy lives in plugins/data-retention/usage.js and the two are
# compared in the retention tests.

MB = 1000 * 1000
WARN_PCT = 80
CRITICAL_PCT = 95
DISK_MARGIN = 0.95

num = (v) -> if Number.isFinite(v) and v > 0 then v else 0
round1 = (v) -> Math.round(v * 10) / 10

warningLevel = (usagePct) ->
  return 'ok' unless usagePct?
  return 'critical' if usagePct > CRITICAL_PCT
  return 'warn' if usagePct > WARN_PCT
  'ok'

# buildStats, testStats: collStats answers (or null); settings: SystemSetting.data_retention (or null)
computeUsage = (buildStats, testStats, settings) ->
  s = settings or {}
  size = num(buildStats?.size) + num(testStats?.size)
  storage = num(buildStats?.storageSize) + num(testStats?.storageSize)
  index = num(buildStats?.totalIndexSize) + num(testStats?.totalIndexSize)
  dataSize = size + index
  # the ratio stored when retention was enabled wins: after deletes storageSize stays high and would inflate it
  ratio = if s.ratio > 0 then s.ratio else if size > 0 and storage > 0 then Math.round(storage / size * 1000) / 1000 else null
  limitMb = if s.db_storage_limit_mb > 0 then s.db_storage_limit_mb else null
  usagePct = if limitMb then round1(dataSize / (limitMb * MB) * 100) else null
  suggestedQuotaMb = if s.disk_limit_mb > 0 and ratio then Math.floor(s.disk_limit_mb / ratio * DISK_MARGIN) else null
  {
    dataSize: dataSize
    storageSize: storage
    indexSize: index
    ratio: ratio
    limitMb: limitMb
    usagePct: usagePct
    suggestedQuotaMb: suggestedQuotaMb
    warningLevel: warningLevel(usagePct)
  }

module.exports = { computeUsage, warningLevel, MB, WARN_PCT, CRITICAL_PCT, DISK_MARGIN }
