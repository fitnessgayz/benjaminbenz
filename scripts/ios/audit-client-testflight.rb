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
states = testers.map { |item| item.fetch("attributes")["state"] }.tally
jim = testers.find { |item| item.fetch("attributes")["email"].to_s.downcase == JIM_EMAIL }
aaron = testers.find { |item| item.fetch("attributes")["email"].to_s.downcase == AARON_EMAIL }

puts "Group: #{GROUP_NAME} (#{testers.size} testers)"
puts "Build: #{BUILD_NUMBER}; external state: #{detail['externalBuildState']}; auto notify: #{detail['autoNotifyEnabled']}"
puts "Invitation states: #{states.sort.map { |state, count| "#{state}=#{count}" }.join(', ')}"
puts "Jim Meehan: #{jim ? jim.fetch('attributes')['state'] : 'not in group'}"
puts "Aaron Meier: #{aaron ? 'IN GROUP' : 'excluded'}"
def email_fingerprint(email)
  hash = 0xcbf29ce484222325
  email.to_s.downcase.bytes.each { |byte| hash = ((hash ^ byte) * 0x100000001b3) & 0xffffffffffffffff }
  format("%016x", hash)
end

puts "Tester fingerprints: #{testers.map { |item| email_fingerprint(item.fetch('attributes')['email']) }.sort.join(',')}"
raise "Aaron Meier must remain excluded" if aaron

summary = ENV["GITHUB_STEP_SUMMARY"]
if summary
  File.open(summary, "a") do |file|
    file.puts "Build **#{BUILD_NUMBER}** in **#{GROUP_NAME}**: #{detail['externalBuildState']}."
    file.puts "Testers: #{testers.size}; states: #{states.sort.map { |state, count| "#{state}=#{count}" }.join(', ')}."
    file.puts "Jim Meehan: #{jim ? jim.fetch('attributes')['state'] : 'not in group'}; Aaron Meier: excluded."
  end
end
