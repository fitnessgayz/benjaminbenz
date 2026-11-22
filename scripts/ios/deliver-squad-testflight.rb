#!/usr/bin/env ruby
# Scope all TestFlight writes to the verified Squad build and existing tester.
require "base64"
require "digest"
require "json"
require "jwt"
require "net/http"
require "openssl"
require "uri"

APPLE_HOST = "api.appstoreconnect.apple.com"
APP_ID = "6818409888"
BUNDLE_ID = "com.benjaminbenz.fwb"
APP_VERSION = "100.33.1"
BUILD_NUMBER = "1354.1.0"
PLATFORM = "IOS"
REVIEW_PENDING = %w[WAITING_FOR_BETA_REVIEW IN_BETA_REVIEW].freeze
TESTABLE = %w[BETA_APPROVED READY_FOR_BETA_TESTING IN_BETA_TESTING].freeze

class AppleRequestError < StandardError
  attr_reader :status

  def initialize(method, path, response)
    @status = response.code.to_i
    errors = JSON.parse(response.body.to_s).fetch("errors", [])
    codes = errors.filter_map { |error| error["code"].to_s[/\A[A-Z0-9_.]{1,100}\z/] }.uniq
    super("App Store Connect #{method} #{path} returned HTTP #{@status} #{codes.join(', ')}".rstrip)
  rescue JSON::ParserError
    super("App Store Connect #{method} #{path} returned HTTP #{@status}")
  end
end

class AppStoreConnect
  def initialize
    private_key = OpenSSL::PKey.read(Base64.strict_decode64(ENV.fetch("ASC_PRIVATE_KEY_P8_BASE64").gsub(/\s/, "")))
    now = Time.now.to_i
    @token = JWT.encode(
      { iss: ENV.fetch("ASC_ISSUER_ID"), iat: now, exp: now + 900, aud: "appstoreconnect-v1" },
      private_key,
      "ES256",
      { kid: ENV.fetch("ASC_KEY_ID") }
    )
  end

  def request(method, path, payload = nil)
    uri = URI.join("https://#{APPLE_HOST}/v1/", path)
    unless uri.scheme == "https" && uri.host == APPLE_HOST && uri.port == 443 && !uri.userinfo && uri.path.start_with?("/v1/")
      abort "Invalid App Store Connect URL"
    end

    request = method.new(uri)
    request["Authorization"] = "Bearer #{@token}"
    request["Accept"] = "application/json"
    if payload
      request["Content-Type"] = "application/json"
      request.body = JSON.generate(payload)
    end

    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 30) do |http|
      http.request(request)
    end
    unless response.is_a?(Net::HTTPSuccess)
      raise AppleRequestError.new(request.method, uri.path, response)
    end

    response.body.to_s.empty? ? {} : JSON.parse(response.body)
  end

  def get(path, params = {})
    request(Net::HTTP::Get, params.empty? ? path : "#{path}?#{URI.encode_www_form(params)}")
  end

  def all(path, params = {})
    page = get(path, { "limit" => "200" }.merge(params))
    items = page.fetch("data")
    while (next_url = page.dig("links", "next"))
      page = get(next_url)
      items.concat(page.fetch("data"))
    end
    items
  end

  def post(path, payload)
    request(Net::HTTP::Post, path, payload)
  end
end

def verify_resource_id(resource)
  id = resource.fetch("id")
  abort "Invalid App Store Connect resource ID" unless id.match?(/\A[0-9A-Za-z_-]+\z/)
  id
end

def exact_build(api)
  app = api.get("apps/#{APP_ID}").fetch("data")
  unless app["id"] == APP_ID && app.dig("attributes", "bundleId") == BUNDLE_ID
    abort "App Store Connect returned a different app"
  end

  builds = api.all("builds", {
    "filter[app]" => APP_ID,
    "filter[version]" => BUILD_NUMBER,
    "filter[preReleaseVersion.version]" => APP_VERSION,
    "filter[preReleaseVersion.platform]" => PLATFORM
  })
  abort "Expected exactly one matching iOS build, found #{builds.size}" unless builds.size == 1

  build = builds.first
  attributes = build.fetch("attributes")
  unless attributes["version"] == BUILD_NUMBER && attributes["processingState"] == "VALID" &&
         attributes["expired"] == false && attributes["buildAudienceType"] != "INTERNAL_ONLY"
    abort "The exact build is not yet an eligible, processed TestFlight build"
  end

  build_id = verify_resource_id(build)
  version = api.get("builds/#{build_id}/preReleaseVersion").fetch("data").fetch("attributes")
  unless version["version"] == APP_VERSION && version["platform"] == PLATFORM
    abort "The exact build is on a different version train or platform"
  end
  build_id
end

def exact_tester(api, digest)
  testers = api.all("betaTesters", { "filter[apps]" => APP_ID })
  matches = testers.select do |tester|
    email = tester.dig("attributes", "email").to_s.strip.downcase
    !email.empty? && Digest::SHA256.hexdigest(email) == digest
  end
  abort "Expected exactly one existing tester for the supplied fingerprint, found #{matches.size}" unless matches.size == 1

  verify_resource_id(matches.first)
end

def assigned_groups(api, build_id)
  api.all("apps/#{APP_ID}/betaGroups").select do |group|
    group_id = verify_resource_id(group)
    api.all("betaGroups/#{group_id}/builds").any? { |build| build["id"] == build_id }
  end
end

def assignments(api, build_id)
  [
    assigned_groups(api, build_id),
    api.all("builds/#{build_id}/individualTesters").map { |tester| verify_resource_id(tester) }
  ]
end

def verify_single_audience(groups, individuals, tester_id, required: false)
  abort "The build has an assigned group; the one-tester operation stopped" unless groups.empty?
  unless individuals.empty? || individuals == [tester_id]
    abort "The build has an unexpected individually assigned tester"
  end
  abort "The approved tester is not assigned to this build" if required && individuals != [tester_id]
end

def beta_detail(api, build_id)
  api.get("builds/#{build_id}/buildBetaDetail").fetch("data").fetch("attributes")
end

def external_state(detail)
  state = detail.fetch("externalBuildState")
  abort "Apple returned an invalid external build state" unless state.match?(/\A[A-Z_]+\z/)
  state
end

def submit_review(api, build_id)
  api.post("betaAppReviewSubmissions", {
    data: {
      type: "betaAppReviewSubmissions",
      relationships: { build: { data: { type: "builds", id: build_id } } }
    }
  })
  puts "Submitted the exact build for TestFlight beta review."
rescue AppleRequestError => error
  raise unless error.status == 409
  state = external_state(beta_detail(api, build_id))
  raise unless (REVIEW_PENDING + TESTABLE).include?(state)
  puts "Apple already moved the exact build into beta review or testing."
end

def assign_tester(api, build_id, tester_id)
  api.post("builds/#{build_id}/relationships/individualTesters", {
    data: [{ type: "betaTesters", id: tester_id }]
  })
  puts "Assigned the exact build to the approved individual tester."
rescue AppleRequestError => error
  raise unless error.status == 409
  _, individuals = assignments(api, build_id)
  raise unless individuals == [tester_id]
  puts "The approved individual tester was already assigned."
end

def notify_tester(api, build_id, tester_id, detail)
  state = external_state(detail)
  unless TESTABLE.include?(state)
    abort "Apple reports #{state}; notification requires a build approved for beta testing"
  end
  if detail.fetch("autoNotifyEnabled") || detail["didNotify"] == true
    puts "Apple auto-notify or prior delivery is recorded. No duplicate notification was requested."
    return
  end

  # Include automatically eligible testers in the guard even if Apple does not
  # represent the all-builds group as an explicit build relationship.
  all_builds_groups = api.all("apps/#{APP_ID}/betaGroups").select do |group|
    group.dig("attributes", "hasAccessToAllBuilds") == true
  end
  all_builds_groups.each do |group|
    group_id = verify_resource_id(group)
    other_tester = api.all("betaGroups/#{group_id}/betaTesters").any? { |candidate| candidate["id"] != tester_id }
    abort "An all-builds group has another tester; no build-wide notification was requested" if other_tester
  end

  groups, individuals = assignments(api, build_id)
  verify_single_audience(groups, individuals, tester_id, required: true)
  api.post("buildBetaNotifications", {
    data: {
      type: "buildBetaNotifications",
      relationships: { build: { data: { type: "builds", id: build_id } } }
    }
  })
  puts "Apple accepted the TestFlight build notification for the approved tester."
end

def report(build_id, tester_id, detail, groups, individuals)
  state = external_state(detail)
  puts "Verified App Store Connect #{APP_VERSION} (#{BUILD_NUMBER}), #{PLATFORM}, build ID #{build_id}."
  puts "External testing: #{state}. Auto-notify enabled: #{detail.fetch('autoNotifyEnabled')}."
  puts "Explicit groups: #{groups.size}. Individual assignments: #{individuals.size}. Approved tester assigned: #{individuals.include?(tester_id)}."
end

def run
  action = ARGV.fetch(0) { ENV.fetch("TESTFLIGHT_ACTION", "audit_squad") }
  unless %w[audit_squad deliver_squad notify_squad].include?(action)
    abort "Unsupported Squad TestFlight action"
  end
  digest = ENV.fetch("TESTFLIGHT_TESTER_SHA256")
  abort "Expected a SHA-256 tester fingerprint" unless digest.match?(/\A[a-f0-9]{64}\z/)

  api = AppStoreConnect.new
  build_id = exact_build(api)
  tester_id = exact_tester(api, digest)
  detail = beta_detail(api, build_id)
  groups, individuals = assignments(api, build_id)
  report(build_id, tester_id, detail, groups, individuals)
  return if action == "audit_squad"

  if action == "notify_squad"
    verify_single_audience(groups, individuals, tester_id, required: true)
    notify_tester(api, build_id, tester_id, detail)
    groups, individuals = assignments(api, build_id)
    return report(build_id, tester_id, beta_detail(api, build_id), groups, individuals)
  end

  verify_single_audience(groups, individuals, tester_id)
  state = external_state(detail)
  if state == "READY_FOR_BETA_SUBMISSION"
    submit_review(api, build_id)
  elsif !(REVIEW_PENDING + TESTABLE).include?(state)
    abort "Apple reports #{state}; the build cannot yet be delivered for external testing"
  end
  assign_tester(api, build_id, tester_id) if individuals.empty?
  groups, individuals = assignments(api, build_id)
  verify_single_audience(groups, individuals, tester_id, required: true)
  report(build_id, tester_id, beta_detail(api, build_id), groups, individuals)
end

if $PROGRAM_NAME == __FILE__
  begin
    run
  rescue AppleRequestError => error
    abort error.message
  end
end
