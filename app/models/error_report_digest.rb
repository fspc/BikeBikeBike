# Batch-delivers the day's error reports in a single email, replacing the
# old one-email-per-report behaviour of UserMailer#error_report, and prunes
# report/request history beyond RETENTION_DAYS so the tables stay bounded.
#
# Triggered by the ofelia job "bikebike-error-digest" (docker-compose.yml
# labels), which runs daily at 03:55 UTC — 22:55 ET (EST) / 23:55 ET (EDT),
# chosen so the run always falls on the intended America/New_York calendar
# day in both daylight-saving seasons:
#
#   docker exec bikebike bin/rails runner ErrorReportDigest.deliver_today!
#
# Empty days send nothing (the email-volume goal: at most one report email
# per day, only on days that actually have reports). The prune step runs
# every night regardless of whether anything was sent.
class ErrorReportDigest
  TZ = ActiveSupport::TimeZone['America/New_York']
  RETENTION_DAYS = 90
  PRUNE_BATCH = 10_000

  def self.deliver_today!
    sent = deliver_on(TZ.today)
    prune!(RETENTION_DAYS)
    sent
  end

  def self.deliver_on(day = TZ.today)
    reports = Report.where(created_at: day.beginning_of_day..day.end_of_day)
                    .order(:created_at, :id)
                    .to_a
    raw = reports.size
    reports = hygiene(reports)
    if reports.empty?
      if raw > 0
        puts "ErrorReportDigest: #{raw} report(s) for #{day} were blank/duplicate - nothing sent"
      else
        puts "ErrorReportDigest: no reports for #{day} - nothing sent"
      end
      return false
    end
    UserMailer.error_report_digest(reports, day.to_s).deliver_now
    suppressed = raw - reports.size
    note = suppressed > 0 ? " (#{suppressed} blank/duplicate suppressed)" : ""
    puts "ErrorReportDigest: sent #{reports.size} report(s) for #{day}#{note}"
    true
  end

  # Reports with no signature carry no signal (scanners POSTing empty params
  # to /js_error/); exact [source, signature] duplicates (a crawler retrying
  # one error) collapse to their first occurrence.
  def self.hygiene(reports)
    reports.reject { |r| r.signature.blank? }
           .uniq { |r| [r.source.to_s, r.signature.to_s] }
  end

  # Deletes reports older than +days+, then requests from the same window.
  # Both tables share the horizon so every RETAINED report keeps its detail
  # row (a report is always created together with its request). Batched
  # (PRUNE_BATCH ids per statement) to keep locks short; idempotent, so the
  # nightly ofelia run is safe to repeat or replay.
  def self.prune!(days = RETENTION_DAYS)
    cutoff = Time.now.utc - days.days

    deleted_reports = 0
    loop do
      ids = Report.where('created_at < ?', cutoff).limit(PRUNE_BATCH).pluck(:id)
      break if ids.empty?
      deleted_reports += Report.where(id: ids).delete_all
    end

    deleted_requests = 0
    loop do
      ids = Request.where('created_at < ?', cutoff).limit(PRUNE_BATCH).pluck(:id)
      break if ids.empty?
      deleted_requests += Request.where(id: ids).delete_all
    end

    puts "ErrorReportDigest: pruned #{deleted_reports} reports and " \
         "#{deleted_requests} requests older than #{days} days"
    [deleted_reports, deleted_requests]
  end
end
