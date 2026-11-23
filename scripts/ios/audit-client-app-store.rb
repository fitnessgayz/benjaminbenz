require "base64"
require "json"
require "jwt"
require "net/http"
require "openssl"
require "uri"

APP_ID = "6818409888"
APP_API = "https://api.appstoreconnect.apple.com"
STORE_NAME = "GRUNTR training app"
CLIENT_AUTH_API = "https://qukdfjeupjhpthfbaonv.supabase.co"
CLIENT_PUBLISHABLE_KEY = "sb_publishable_qeOpd7yy_l0K2iwm7ri6VA_EqD7NOjy"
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

def update_resource(token, resource, id, attributes)
  uri = URI("#{APP_API}/v1/#{resource}/#{id}")
  response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 20) do |http|
    request = Net::HTTP::Patch.new(uri)
    request["Authorization"] = "Bearer #{token}"
    request["Content-Type"] = "application/json"
    request.body = JSON.generate(data: { id: id, type: resource, attributes: attributes })
    http.request(request)
  end
  return if response.is_a?(Net::HTTPSuccess)

  errors = JSON.parse(response.body).fetch("errors", []).map { |error| error.slice("code", "title", "detail") }
  abort JSON.generate(check: resource, status: response.code, errors: errors)
end

def presence(attributes, *fields)
  fields.to_h { |field| [field, !attributes[field].to_s.strip.empty?] }
end

def client_auth_request(path, method, body: nil, token: nil)
  uri = URI(CLIENT_AUTH_API + path)
  request = method.new(uri)
  request["apikey"] = CLIENT_PUBLISHABLE_KEY
  request["Authorization"] = "Bearer #{token}" if token
  if body
    request["Content-Type"] = "application/json"
    request.body = JSON.generate(body)
  end
  Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 20) { |http| http.request(request) }
end

def check_reviewer_sign_in(attributes)
  email, password = attributes.values_at("demoAccountName", "demoAccountPassword")
  abort "Reviewer sign-in not configured" if attributes["demoAccountRequired"] != true || email.to_s.empty? || password.to_s.empty?

  login = client_auth_request("/auth/v1/token?grant_type=password", Net::HTTP::Post, body: { email: email, password: password })
  unless login.is_a?(Net::HTTPSuccess)
    code = JSON.parse(login.body).slice("error_code", "code").values.first
    abort JSON.generate(check: "Reviewer sign-in", status: login.code, code: code)
  end
  session = JSON.parse(login.body)
  token = session.fetch("access_token")
  begin
    user = client_auth_request("/auth/v1/user", Net::HTTP::Get, token: token)
    role = client_auth_request("/rest/v1/rpc/is_coach_admin", Net::HTTP::Post, body: {}, token: token)
    identity_matches = user.is_a?(Net::HTTPSuccess) && JSON.parse(user.body)["id"] == session.dig("user", "id")
    client_role = role.is_a?(Net::HTTPSuccess) && JSON.parse(role.body) == false
    puts JSON.generate(check: "Reviewer sign-in", password_accepted: true, identity_matches: identity_matches, client_role: client_role)
    abort "Reviewer account failed production identity or client role verification" unless identity_matches && client_role
  ensure
    logout = client_auth_request("/auth/v1/logout?scope=local", Net::HTTP::Post, token: token)
    puts JSON.generate(check: "Reviewer smoke test session closed", success: logout.is_a?(Net::HTTPSuccess))
  end
end

app = values(get(token, "App", "/v1/apps/#{APP_ID}"))
abort "Client app lookup failed" unless app["bundleId"] == "com.benjaminbenz.fwb"
puts JSON.generate(check: "App", attributes: app.slice("name", "bundleId", "primaryLocale", "contentRightsDeclaration"))

versions = get(token, "Versions", "/v1/apps/#{APP_ID}/appStoreVersions", "filter[platform]" => "IOS", "limit" => "10")
abort "Version lookup failed" unless versions
version_rows = versions.fetch("data")
puts JSON.generate(check: "Versions", versions: version_rows.map { |v| v.fetch("attributes").slice("versionString", "appStoreState", "appVersionState", "releaseType", "copyright") })

infos = get(token, "App information", "/v1/apps/#{APP_ID}/appInfos", "limit" => "10")
draft_versions = version_rows.select do |version|
  attributes = version.fetch("attributes")
  attributes["versionString"] == "100.33.1" && attributes["appStoreState"] == "PREPARE_FOR_SUBMISSION"
end
abort "Expected a single editable client listing and its en-US primary locale" unless draft_versions.one? && app["primaryLocale"] == "en-US"
draft_infos = infos.fetch("data").select { |info| info.dig("attributes", "appStoreState") == "PREPARE_FOR_SUBMISSION" }
abort "Expected a single editable App Info record" unless draft_infos.one?
info_id = draft_infos.first.fetch("id")
listing = get(token, "Draft listing localizations", "/v1/appInfos/#{info_id}/appInfoLocalizations")
localizations = listing.fetch("data").select { |item| item.dig("attributes", "locale") == "en-US" }
abort "Expected a single English (U.S.) localization" unless localizations.one?
localization = localizations.first
old_name = localization.dig("attributes", "name")
abort "Found an unexpected draft listing name" unless ["FWB Training Client", STORE_NAME].include?(old_name)
update_resource(token, "appInfoLocalizations", localization.fetch("id"), name: STORE_NAME) if old_name != STORE_NAME
verified = values(get(token, "Verify draft listing name", "/v1/appInfoLocalizations/#{localization.fetch('id')}"))
abort "Draft listing name failed verification" unless verified["name"] == STORE_NAME
puts JSON.generate(check: "Confirmed draft listing name", name: verified["name"], changed: old_name != STORE_NAME)

if %w[update_store_age_rating verify_store_age_rating].include?(ENV["APP_STORE_ACTION"])
  existing = get(token, "Read draft age rating", "/v1/appInfos/#{info_id}/ageRatingDeclaration")
  declaration = existing.fetch("data")
  answers = {
    "healthOrWellnessTopics" => true,
    "userGeneratedContent" => true,
    "socialMedia" => true,
    "messagingAndChat" => true,
    "contests" => "FREQUENT",
    "parentalControls" => false,
    "ageAssurance" => false,
    "socialMediaAgeRestricted" => false,
    "advertising" => true,
    "unrestrictedWebAccess" => false,
    "gambling" => false,
    "lootBox" => false,
    "gamblingSimulated" => "NONE",
    "profanityOrCrudeHumor" => "NONE",
    "alcoholTobaccoOrDrugUseOrReferences" => "NONE",
    "horrorOrFearThemes" => "NONE",
    "matureOrSuggestiveThemes" => "NONE",
    "medicalOrTreatmentInformation" => "NONE",
    "sexualContentOrNudity" => "NONE",
    "sexualContentGraphicAndNudity" => "NONE",
    "gunsOrOtherWeapons" => "NONE",
    "violenceCartoonOrFantasy" => "NONE",
    "violenceRealistic" => "NONE",
    "violenceRealisticProlongedGraphicOrSadistic" => "NONE"
  }
  id = declaration.fetch("id")
  original = declaration.fetch("attributes")
  if ENV["APP_STORE_ACTION"] == "update_store_age_rating" && original.slice(*answers.keys) != answers
    update_resource(token, "ageRatingDeclarations", id, answers)
  end
  saved = values(get(token, "Verify draft age rating", "/v1/appInfos/#{info_id}/ageRatingDeclaration"))
  app_info = values(get(token, "Verify resulting app ratings", "/v1/appInfos/#{info_id}"))
  puts JSON.generate(check: "Age rating answers", saved: saved.slice(*answers.keys),
    different: answers.keys.reject { |field| saved[field] == answers[field] },
    ratings: app_info.select { |key, _| key.downcase.include?("agerating") })
  exit
end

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
    check_reviewer_sign_in(attrs) if number == "100.33.1"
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
