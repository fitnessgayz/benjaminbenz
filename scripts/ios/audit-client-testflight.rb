#!/usr/bin/env ruby
# Read-only audit of the exact client build and external TestFlight group.
require "base64"
require "json"
require "jwt"
require "net/http"
require "openssl"
require "uri"

APP_ID = "6818409888"
GROUP_NAME = "FWB Client Ben Only"
BUILD_NUMBER = "1216.1.0"
JIM_EMAIL = "james.r.meehan@gmail.com"
AARON_EMAIL = "arm99jam@gmail.com"
ACTION = ENV.fetch("TESTFLIGHT_ACTION", "audit_testers")
raise "Unsupported TestFlight action" unless %w[audit_testers resend_pending add_jim notify_build].include?(ACTION)

private_key = OpenSSL::PKey.read(Base64.decode64(ENV.fetch("ASC_PRIVATE_KEY_P8_BASE64")))
now = Time.now.to_i
token = JWT.encode(
  { iss: ENV.fetch("ASC_ISSUER_ID"), iat: now, exp: now + 900, aud: "appstoreconnect-v1" },
  private_key,
  "ES256",
  { kid: ENV.fetch("ASC_KEY_ID") }
)

def request_json(url, token)
  uri = URI(url)
  response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 30) do |http|
    request = Net::HTTP::Get.new(uri)
    request["Authorization"] = "Bearer #{token}"
    request["Accept"] = "application/json"
    http.request(request)
  end
  raise "App Store Connect #{response.code} for #{uri.path}: #{response.body.to_s[0, 300]}" unless response.is_a?(Net::HTTPSuccess)

  JSON.parse(response.body)
end

def post_json(path, payload, token)
  uri = URI("https://api.appstoreconnect.apple.com/v1/#{path}")
  5.times do |attempt|
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 30) do |http|
      request = Net::HTTP::Post.new(uri)
      request["Authorization"] = "Bearer #{token}"
      request["Content-Type"] = "application/json"
      request.body = JSON.generate(payload)
      http.request(request)
    end
    return response.body.to_s.empty? ? {} : JSON.parse(response.body) if response.is_a?(Net::HTTPSuccess)
    if (response.code.to_i == 429 || response.code.to_i >= 500) && attempt < 4
      sleep(2**attempt)
      next
    end
    raise "App Store Connect #{response.code} for #{uri.path}: #{response.body.to_s[0, 300]}"
  end
end

def resend_invitation(tester, token)
  post_json("betaTesterInvitations", {
    data: {
      type: "betaTesterInvitations",
      relationships: {
        app: { data: { type: "apps", id: APP_ID } },
        betaTester: { data: { type: "betaTesters", id: tester.fetch("id") } }
      }
    }
  }, token)
end

def all_items(path, token)
  next_url = "https://api.appstoreconnect.apple.com/v1/#{path}"
  items = []
  while next_url
    page = request_json(next_url, token)
    items.concat(page.fetch("data"))
    next_url = page.fetch("links", {})["next"]
  end
  items
end

groups = all_items("apps/#{APP_ID}/betaGroups?limit=200", token)
group = groups.find { |item| item.fetch("attributes").fetch("name") == GROUP_NAME }
raise "Expected external client group is missing" unless group
raise "Client group is internal" if group.fetch("attributes")["isInternalGroup"]

builds = all_items("betaGroups/#{group.fetch('id')}/builds?limit=200", token)
build = builds.find { |item| item.fetch("attributes")["version"] == BUILD_NUMBER }
raise "Build #{BUILD_NUMBER} is not assigned to #{GROUP_NAME}" unless build

detail = request_json("https://api.appstoreconnect.apple.com/v1/builds/#{build.fetch('id')}/buildBetaDetail", token).fetch("data").fetch("attributes")
testers = all_items("betaGroups/#{group.fetch('id')}/betaTesters?limit=200", token)
assigned_groups = groups.select do |candidate|
  all_items("betaGroups/#{candidate.fetch('id')}/builds?limit=200", token).any? { |item| item.fetch("id") == build.fetch("id") }
end
individual_testers = all_items("builds/#{build.fetch('id')}/individualTesters?limit=200", token)
states = testers.map { |item| item.fetch("attributes")["state"] }.tally
jim = testers.find { |item| item.fetch("attributes")["email"].to_s.downcase == JIM_EMAIL }
aaron = testers.find { |item| item.fetch("attributes")["email"].to_s.downcase == AARON_EMAIL }

puts "Group: #{GROUP_NAME} (#{testers.size} testers)"
puts "Build: #{BUILD_NUMBER}; external state: #{detail['externalBuildState']}; auto notify: #{detail['autoNotifyEnabled']}"
puts "Invitation states: #{states.sort.map { |state, count| "#{state}=#{count}" }.join(', ')}"
puts "Assigned groups: #{assigned_groups.map { |item| item.fetch('attributes')['name'] }.sort.join(', ')}; individual testers: #{individual_testers.size}"
puts "Jim Meehan: #{jim ? jim.fetch('attributes')['state'] : 'not in group'}"
puts "Aaron Meier: #{aaron ? 'IN GROUP' : 'excluded'}"
def email_fingerprint(email)
  hash = 0xcbf29ce484222325
  email.to_s.downcase.bytes.each { |byte| hash = ((hash ^ byte) * 0x100000001b3) & 0xffffffffffffffff }
  format("%016x", hash)
end

puts "Tester fingerprints: #{testers.map { |item| email_fingerprint(item.fetch('attributes')['email']) }.sort.join(',')}"
raise "Aaron Meier must remain excluded" if aaron

if ACTION != "audit_testers"
  raise "Build is not available to external testers" unless detail["externalBuildState"] == "IN_BETA_TESTING"
  raise "Build has expired" if build.fetch("attributes")["expired"]
end

if ACTION == "resend_pending"
  pending = testers.select { |item| item.fetch("attributes")["state"] == "INVITED" }
  pending.reject! { |item| [AARON_EMAIL, JIM_EMAIL].include?(item.fetch("attributes")["email"].to_s.downcase) }
  pending.each_with_index do |tester, index|
    resend_invitation(tester, token)
    puts "Resent invitation #{index + 1}/#{pending.size}"
    sleep 0.4
  end
  puts "Resent #{pending.size} pending TestFlight invitations; Jim was not added in this step."
elsif ACTION == "add_jim"
  raise "Jim is already in group" if jim
  query = URI.encode_www_form("filter[email]" => JIM_EMAIL, "limit" => "200")
  matches = all_items("betaTesters?#{query}", token)
  jim_tester = matches.find { |item| item.fetch("attributes")["email"].to_s.downcase == JIM_EMAIL }
  unless jim_tester
    jim_tester = post_json("betaTesters", {
      data: {
        type: "betaTesters",
        attributes: { email: JIM_EMAIL, firstName: "Jim", lastName: "Meehan" },
        relationships: { betaGroups: { data: [{ type: "betaGroups", id: group.fetch("id") }] } }
      }
    }, token).fetch("data")
  end
  current = all_items("betaGroups/#{group.fetch('id')}/betaTesters?limit=200", token)
  unless current.any? { |item| item.fetch("id") == jim_tester.fetch("id") }
    post_json("betaGroups/#{group.fetch('id')}/relationships/betaTesters", {
      data: [{ type: "betaTesters", id: jim_tester.fetch("id") }]
    }, token)
  end
  updated = all_items("betaGroups/#{group.fetch('id')}/betaTesters?limit=200", token)
  verified_jim = updated.find { |item| item.fetch("attributes")["email"].to_s.downcase == JIM_EMAIL }
  raise "Jim was not added to the approved group" unless verified_jim
  raise "Aaron Meier was unexpectedly added" if updated.any? { |item| item.fetch("attributes")["email"].to_s.downcase == AARON_EMAIL }
  resend_invitation(verified_jim, token) if verified_jim.fetch("attributes")["state"] == "INVITED"
  puts "Jim Meehan is in #{GROUP_NAME}; state: #{verified_jim.fetch('attributes')['state']}; Aaron remains excluded."
elsif ACTION == "notify_build"
  raise "Unexpected groups assigned to build" unless assigned_groups.map { |item| item.fetch("id") } == [group.fetch("id")]
  raise "Unexpected individual testers assigned to build" unless individual_testers.empty?
  post_json("buildBetaNotifications", {
    data: {
      type: "buildBetaNotifications",
      relationships: { build: { data: { type: "builds", id: build.fetch("id") } } }
    }
  }, token)
  puts "Requested TestFlight notification for build #{BUILD_NUMBER} to the approved group."
end

summary = ENV["GITHUB_STEP_SUMMARY"]
if summary
  File.open(summary, "a") do |file|
    file.puts "Build **#{BUILD_NUMBER}** in **#{GROUP_NAME}**: #{detail['externalBuildState']}."
    file.puts "Testers: #{testers.size}; states: #{states.sort.map { |state, count| "#{state}=#{count}" }.join(', ')}."
    file.puts "Jim Meehan: #{jim ? jim.fetch('attributes')['state'] : 'not in group'}; Aaron Meier: excluded."
  end
end
