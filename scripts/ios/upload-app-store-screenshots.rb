#!/usr/bin/env ruby
# frozen_string_literal: true

require "base64"
require "digest"
require "json"
require "net/http"
require "openssl"
require "optparse"
require "uri"

APP_ID = "6818409888"
BUNDLE_ID = "com.benjaminbenz.fwb"
VERSION = "100.33.1"
BUILD_LABEL = "1373-1-0"
LOCALE = "en-US"
ASC_HOST = "api.appstoreconnect.apple.com"
DISPLAY_SIZES = {
  "iphone" => ["APP_IPHONE_61", [1206, 2622]],
  "iphone-large" => ["APP_IPHONE_67", [1320, 2868]],
  "watch" => ["APP_WATCH_SERIES_7", [396, 484]]
}.freeze
MAX_PER_DISPLAY = 10
SCREENSHOT_FIELDS = %w[fileName fileSize sourceFileChecksum assetDeliveryState uploadOperations].join(",")
PENDING = %w[UPLOAD_COMPLETE PROCESSING].freeze
REQUEST_ERRORS = [IOError, EOFError, SocketError, Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNRESET].freeze

ImageFile = Struct.new(:filename, :bytes, :checksum, :dimensions, keyword_init: true)

def png_dimensions(bytes)
  raise "Invalid PNG header" unless bytes.start_with?("\x89PNG\r\n\x1A\n".b) && bytes.byteslice(12, 4) == "IHDR" && bytes.byteslice(8, 4).unpack1("N") == 13

  width, height, depth, color = bytes.byteslice(16, 10).unpack("NNCC")
  raise "Use an opaque 8-bit RGB PNG" unless depth == 8 && color == 2

  offset = 8
  while offset + 12 <= bytes.bytesize
    length = bytes.byteslice(offset, 4).unpack1("N")
    type = bytes.byteslice(offset + 4, 4)
    offset += length + 12
    raise "Truncated PNG" if offset > bytes.bytesize
    raise "Use an opaque PNG" if type == "tRNS"
    return [width, height] if type == "IEND" && offset == bytes.bytesize
  end
  raise "PNG end marker missing"
end

def read_images(platform, directory, dimensions)
  raise "Missing screenshot directory: #{directory}" unless File.directory?(directory)
  paths = Dir.glob(File.join(directory, "*.png")).sort
  raise "Expected 1–#{MAX_PER_DISPLAY} screenshots in #{directory}" unless (1..MAX_PER_DISPLAY).cover?(paths.size)

  paths.map do |path|
    basename = File.basename(path)
    raise "Invalid screenshot filename: #{basename}" unless basename.match?(/\A[0-9]{2}-[a-z0-9-]+\.png\z/)

    bytes = File.binread(path)
    actual = png_dimensions(bytes)
    raise "#{path} has #{actual.join('×')}, expected #{dimensions.join('×')}" unless actual == dimensions

    ImageFile.new(filename: "gruntr-#{BUILD_LABEL}-#{platform}-#{basename}", bytes: bytes,
                  checksum: Digest::MD5.hexdigest(bytes), dimensions: actual)
  end
end

class AppStoreConnect
  def initialize
    @key = OpenSSL::PKey.read(Base64.strict_decode64(ENV.fetch("ASC_PRIVATE_KEY_P8_BASE64").gsub(/\s+/, "")))
    @issuer = ENV.fetch("ASC_ISSUER_ID")
    @key_id = ENV.fetch("ASC_KEY_ID")
  rescue KeyError, ArgumentError, OpenSSL::PKey::PKeyError
    raise "Set ASC_ISSUER_ID, ASC_KEY_ID, and ASC_PRIVATE_KEY_P8_BASE64 using the existing release credentials"
  end

  def collection(path, query = {})
    records = []
    next_path = path
    while next_path
      document = request(Net::HTTP::Get, next_path, query: query)
      records.concat(document.fetch("data"))
      next_path = document.dig("links", "next")
      query = {}
    end
    records
  end

  def request(method, path, query: {}, data: nil)
    uri = URI.join("https://#{ASC_HOST}", path)
    unless uri.scheme == "https" && uri.host == ASC_HOST && uri.port == 443 && uri.userinfo.nil? &&
           uri.path.start_with?("/v1/")
      raise "Unexpected App Store Connect API URL"
    end

    uri.query = URI.encode_www_form(query) unless query.empty?
    request = method.new(uri)
    request["Authorization"] = "Bearer #{token}"
    request["Accept"] = "application/json"
    if data
      request["Content-Type"] = "application/json"
      request.body = JSON.generate(data: data)
    end
    response = perform(uri, request)
    return {} if response.code == "204"
    return JSON.parse(response.body) if response.is_a?(Net::HTTPSuccess)

    errors = (JSON.parse(response.body).fetch("errors", []) rescue [])
    labels = errors.map { |error| [error["code"], error["title"]].compact.join(" ") }
    raise "#{method::METHOD} #{uri.path} returned HTTP #{response.code} #{labels.join(', ')}".strip
  end

  def upload(operation, bytes)
    uri = URI(operation.fetch("url"))
    unless operation["method"] == "PUT" && uri.scheme == "https" &&
           uri.host&.end_with?(".apple.com") && uri.port == 443 && uri.userinfo.nil?
      raise "Apple returned an unexpected screenshot upload destination or method"
    end

    request = Net::HTTP::Put.new(uri)
    operation.fetch("requestHeaders").each do |header|
      name = header.fetch("name")
      raise "Unexpected upload authentication header" if %w[authorization cookie host].include?(name.downcase)

      request[name] = header.fetch("value")
    end
    request.body = bytes
    3.times do |attempt|
      begin
        response = perform(uri, request)
        return if response.is_a?(Net::HTTPSuccess)
        raise "Screenshot chunk upload returned HTTP #{response.code}" unless [429, 500, 502, 503, 504].include?(response.code.to_i)

        raise "Screenshot chunk upload failed after repeated HTTP #{response.code}" if attempt == 2
      rescue *REQUEST_ERRORS
        raise "Screenshot chunk upload timed out or the transport was interrupted" if attempt == 2
      end
      sleep(attempt + 1)
    end
  end

  private

  def perform(uri, request)
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 12, read_timeout: 45) do |http|
      http.max_retries = 0
      http.request(request)
    end
  end

  def token
    now = Time.now.to_i
    head = { alg: "ES256", kid: @key_id, typ: "JWT" }
    claims = { iss: @issuer, iat: now, exp: now + 600, aud: "appstoreconnect-v1" }
    signing_input = [head, claims].map { |part| encode(JSON.generate(part)) }.join(".")
    der = @key.dsa_sign_asn1(Digest::SHA256.digest(signing_input))
    signature = OpenSSL::ASN1.decode(der).value.map do |part|
      [part.value.to_s(16).rjust(64, "0")].pack("H*")
    end.join
    "#{signing_input}.#{encode(signature)}"
  end

  def encode(bytes)
    Base64.urlsafe_encode64(bytes, padding: false)
  end
end

def exact_draft_localization(client)
  app = client.request(Net::HTTP::Get, "/v1/apps/#{APP_ID}").fetch("data").fetch("attributes")
  unless app["bundleId"] == BUNDLE_ID && app["primaryLocale"] == LOCALE
    raise "App Store Connect returned the wrong bundle or primary locale"
  end

  versions = client.collection("/v1/apps/#{APP_ID}/appStoreVersions",
                               "filter[platform]" => "IOS", "filter[versionString]" => VERSION)
  editable = versions.select do |version|
    attrs = version.fetch("attributes")
    attrs["platform"] == "IOS" && attrs["versionString"] == VERSION &&
      attrs["appStoreState"] == "PREPARE_FOR_SUBMISSION"
  end
  raise "Expected exactly one editable iOS #{VERSION} version" unless editable.one?

  version_id = editable.first.fetch("id")
  locales = client.collection("/v1/appStoreVersions/#{version_id}/appStoreVersionLocalizations")
    .select { |item| item.dig("attributes", "locale") == LOCALE }
  raise "Expected exactly one editable #{LOCALE} localization" unless locales.one?

  locales.first.fetch("id")
end

def asset_state(asset)
  asset.fetch("attributes").fetch("assetDeliveryState").fetch("state")
end

def verify_identity(asset, image)
  attrs = asset.fetch("attributes")
  matches = attrs["fileName"] == image.filename && attrs["fileSize"] == image.bytes.bytesize
  checksum_matches = attrs["sourceFileChecksum"].to_s.downcase == image.checksum
  same_asset = matches && (checksum_matches || (asset_state(asset) == "AWAITING_UPLOAD" && attrs["sourceFileChecksum"].nil?))
  raise "Filename or checksum collision for #{image.filename}. Existing assets were preserved." unless same_asset
end

def wait_until_complete(client, identifier, image)
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  loop do
    asset = client.request(Net::HTTP::Get, "/v1/appScreenshots/#{identifier}").fetch("data")
    state = asset_state(asset)
    raise "#{image.filename} processing failed (#{state}). Asset #{identifier} was preserved." unless state == "COMPLETE" || PENDING.include?(state)

    if state == "COMPLETE"
      verify_identity(asset, image)
      return
    end
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    raise "#{image.filename} is still #{state}. Rerun to check asset #{identifier}." if elapsed >= 300

    sleep 3
  end
end

def upload_parts(client, asset, image)
  operations = asset.fetch("attributes").fetch("uploadOperations").sort_by { |part| part.fetch("offset") }
  cursor = 0
  operations.each do |operation|
    offset = operation.fetch("offset")
    length = operation.fetch("length")
    raise "Screenshot upload chunks do not match the file" unless
      offset.is_a?(Integer) && length.is_a?(Integer) && offset == cursor && length.positive? &&
      cursor + length <= image.bytes.bytesize

    cursor += length
  end
  raise "Screenshot upload chunks do not cover the file" unless cursor == image.bytes.bytesize

  operations.each do |operation|
    client.upload(operation, image.bytes.byteslice(operation.fetch("offset"), operation.fetch("length")))
  end
end

def reserve_or_resume(client, set_id, asset, image)
  if asset.nil?
    asset = client.request(Net::HTTP::Post, "/v1/appScreenshots", data: {
      type: "appScreenshots", attributes: { fileName: image.filename, fileSize: image.bytes.bytesize },
      relationships: { appScreenshotSet: { data: { type: "appScreenshotSets", id: set_id } } }
    }).fetch("data")
  end
  identifier = asset.fetch("id")
  current_state = asset_state(asset)
  case current_state
  when "COMPLETE"
    verify_identity(asset, image)
    puts JSON.generate(status: "already_complete", filename: image.filename, id: identifier)
    return identifier
  when "AWAITING_UPLOAD"
    verify_identity(asset, image)
    upload_parts(client, asset, image)
    client.request(Net::HTTP::Patch, "/v1/appScreenshots/#{identifier}", data: {
      type: "appScreenshots", id: identifier, attributes: { uploaded: true, sourceFileChecksum: image.checksum }
    })
  else
    raise "#{image.filename} is in unexpected state #{current_state}. Asset #{identifier} was preserved." unless PENDING.include?(current_state)
  end

  wait_until_complete(client, identifier, image)
  puts JSON.generate(status: "complete", filename: image.filename, id: identifier)
  identifier
end

def put_current_screenshots_first(client, set_id, current_ids)
  path = "/v1/appScreenshotSets/#{set_id}/relationships/appScreenshots"
  previous = client.collection(path).map { |item| item.fetch("id") }
  raise "A verified screenshot is missing from the target set" unless (current_ids - previous).empty?

  desired = current_ids + (previous - current_ids)
  return if previous == desired

  client.request(Net::HTTP::Patch, path, data: desired.map { |id| { type: "appScreenshots", id: id } })
  actual = client.collection(path).map { |item| item.fetch("id") }
  raise "Could not verify the new screenshot order" unless actual == desired

  puts JSON.generate(status: "current_screenshots_first", total: actual.size, current: current_ids.size)
end

def prepare(client, localization_id, images_by_platform)
  sets = client.collection("/v1/appStoreVersionLocalizations/#{localization_id}/appScreenshotSets")
  images_by_platform.map do |platform, images|
    display, = DISPLAY_SIZES.fetch(platform)
    matching_sets = sets.select { |set| set.dig("attributes", "screenshotDisplayType") == display }
    raise "Found multiple screenshot sets for #{display}" if matching_sets.size > 1

    set = matching_sets.first
    set_id = set && set.fetch("id")
    existing = if set_id
      client.collection("/v1/appScreenshotSets/#{set_id}/appScreenshots", "fields[appScreenshots]" => SCREENSHOT_FIELDS)
    else
      []
    end
    by_filename = existing.group_by { |asset| asset.dig("attributes", "fileName") }
    images.each do |image|
      matches = by_filename.fetch(image.filename, [])
      raise "Duplicate existing filename #{image.filename}" if matches.size > 1

      if (asset = matches.first)
        state = asset_state(asset)
        raise "#{image.filename} has an existing asset in state #{state}" unless
          PENDING.include?(state) || %w[AWAITING_UPLOAD COMPLETE].include?(state)

        verify_identity(asset, image) unless PENDING.include?(state)
      end
    end
    additions = images.count { |image| !by_filename.key?(image.filename) }
    raise "Adding #{additions} to #{display} would exceed #{MAX_PER_DISPLAY}. No assets were changed." if
      existing.size + additions > MAX_PER_DISPLAY

    puts JSON.generate(display: display, existing: existing.size, files_to_add: additions,
                       files_to_resume_or_skip: images.size - additions)
    [display, set_id, by_filename, images]
  end
end

def run(argv)
  mode = :local
  directories = {}
  parser = OptionParser.new do |options|
    options.banner = "Usage: upload_screenshots.rb [--check | --upload] --iphone DIR --watch DIR"
    DISPLAY_SIZES.each_key { |platform| options.on("--#{platform} DIR") { |dir| directories[platform] = dir } }
    options.on("--check", "Verify the editable draft and list existing files") { mode = :check }
    options.on("--upload", "Add or resume the supplied screenshot assets on the editable draft") { mode = :upload }
  end
  parser.parse!(argv)
  raise parser.to_s if directories.empty? || !argv.empty?

  images_by_platform = directories.to_h do |platform, directory|
    display, dimensions = DISPLAY_SIZES.fetch(platform)
    images = read_images(platform, directory, dimensions)
    puts JSON.generate(display: display, dimensions: dimensions, verified_files: images.map(&:filename))
    [platform, images]
  end
  return if mode == :local

  client = AppStoreConnect.new
  localization_id = exact_draft_localization(client)
  plans = prepare(client, localization_id, images_by_platform)
  return if mode == :check

  plans.each do |display, set_id, existing, images|
    set_id ||= client.request(Net::HTTP::Post, "/v1/appScreenshotSets", data: {
      type: "appScreenshotSets", attributes: { screenshotDisplayType: display },
      relationships: { appStoreVersionLocalization: { data: { type: "appStoreVersionLocalizations", id: localization_id } } }
    }).fetch("data").fetch("id")
    current_ids = images.map do |image|
      reserve_or_resume(client, set_id, existing.fetch(image.filename, []).first, image)
    end
    put_current_screenshots_first(client, set_id, current_ids)
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    run(ARGV)
  rescue *REQUEST_ERRORS
    abort "Network communication with App Store Connect was interrupted. Rerun to check prior deliveries."
  rescue StandardError => error
    abort error.message
  end
end
