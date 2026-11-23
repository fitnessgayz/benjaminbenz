require "base64"
require "json"
require "jwt"
require "net/http"
require "openssl"
require "uri"

APP_ID = "6818409888"
APP_API = "https://api.appstoreconnect.apple.com"
key = OpenSSL::PKey.read(Base64.decode64(ENV.fetch("ASC_PRIVATE_KEY_P8_BASE64")))
now = Time.now.to_i
token = JWT.encode(
  { iss: ENV.fetch("ASC_ISSUER_ID"), iat: now, exp: now + 900, aud: "appstoreconnect-v1" },
  key, "ES256", { kid: ENV.fetch("ASC_KEY_ID") }
)

def get(token, label, path, params = {})
  uri = URI(APP_API + path)
  uri.query = URI.encode_www_form(params) if params.any?
  response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 20) do |http|
    request = Net::HTTP::Get.new(uri)
    request["Authorization"] = "Bearer #{token}"
    request["Accept"] = "application/json"
    http.request(request)
  end
  return JSON.parse(response.body) if response.is_a?(Net::HTTPSuccess)

  puts JSON.generate(check: label, status: response.code)
  nil
end

def values(document)
  document&.dig("data", "attributes") || {}
end

def presence(attributes, *fields)
  fields.to_h { |field| [field, !attributes[field].to_s.strip.empty?] }
end

app = values(get(token, "App", "/v1/apps/#{APP_ID}"))
abort "Client app lookup failed" unless app["bundleId"] == "com.benjaminbenz.fwb"
puts JSON.generate(check: "App", attributes: app.slice("name", "bundleId", "primaryLocale", "contentRightsDeclaration"))

versions = get(token, "Versions", "/v1/apps/#{APP_ID}/appStoreVersions", "filter[platform]" => "IOS", "limit" => "10")
abort "Version lookup failed" unless versions
version_rows = versions.fetch("data")
puts JSON.generate(check: "Versions", versions: version_rows.map { |v| v.fetch("attributes").slice("versionString", "appStoreState", "appVersionState", "releaseType", "copyright") })

infos = get(token, "App information", "/v1/apps/#{APP_ID}/appInfos", "limit" => "10")
infos&.fetch("data", [])&.first(3)&.each do |info|
  id = info.fetch("id")
  result = get(token, "Age rating", "/v1/appInfos/#{id}/ageRatingDeclaration")
  puts JSON.generate(check: "Age rating", attributes: values(result).slice("sharedLocation", "datingOrRelationships", "gambling", "unrestrictedWebAccess")) if result
  localization = get(token, "App info localizations", "/v1/appInfos/#{id}/appInfoLocalizations", "limit" => "10")
  puts JSON.generate(check: "App info localizations", locales: localization.fetch("data").map { |l|
    attrs = l.fetch("attributes")
    attrs.slice("locale").merge(presence(attrs, "privacyPolicyUrl", "privacyChoicesUrl"))
  }) if localization
end

submissions = get(token, "Review submissions", "/v1/apps/#{APP_ID}/reviewSubmissions", "limit" => "5")
puts JSON.generate(check: "Review submissions", submissions: submissions.fetch("data").map { |s| s.fetch("attributes").slice("state", "platform") }) if submissions

prices = get(token, "Pricing", "/v1/apps/#{APP_ID}/appPriceSchedule")
puts JSON.generate(check: "Pricing", schedule_exists: !prices["data"].nil?) if prices

version_rows.reject { |v| %w[READY_FOR_DISTRIBUTION READY_FOR_SALE REPLACED_WITH_NEW_VERSION REMOVED_FROM_SALE].include?(v.dig("attributes", "appStoreState")) }.first(2).each do |version|
  id = version.fetch("id")
  number = version.dig("attributes", "versionString")
  build = get(token, "Selected build", "/v1/appStoreVersions/#{id}/build")
  puts JSON.generate(check: "Selected build", version: number, build: values(build).slice("version", "processingState", "usesNonExemptEncryption")) if build

  review = get(token, "Reviewer access", "/v1/appStoreVersions/#{id}/appStoreReviewDetail")
  if review
    attrs = values(review)
    puts JSON.generate(check: "Reviewer access", version: number, login_required: attrs["demoAccountRequired"],
      fields_present: presence(attrs, "demoAccountName", "demoAccountPassword", "contactFirstName", "contactLastName", "contactEmail", "contactPhone", "notes"))
  end

  localizations = get(token, "Version localizations", "/v1/appStoreVersions/#{id}/appStoreVersionLocalizations", "limit" => "20")
  localizations&.fetch("data", [])&.first(8)&.each do |localization|
    attrs = localization.fetch("attributes")
    locale = attrs["locale"]
    puts JSON.generate(check: "Version localization", version: number, locale: locale,
      fields_present: presence(attrs, "description", "keywords", "supportUrl", "marketingUrl", "whatsNew"))
    screenshots = get(token, "Screenshots", "/v1/appStoreVersionLocalizations/#{localization.fetch("id")}/appScreenshotSets",
      "include" => "appScreenshots", "limit" => "30")
    next unless screenshots

    sets = screenshots.fetch("data").map do |set|
      { display: set.dig("attributes", "screenshotDisplayType"), count: Array(set.dig("relationships", "appScreenshots", "data")).size }
    end
    puts JSON.generate(check: "Screenshots", version: number, locale: locale, sets: sets)
  end
end
