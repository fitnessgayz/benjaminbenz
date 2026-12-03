require "base64"
require "fileutils"
require "json"
require "net/http"
require "open3"
require "openssl"
require "securerandom"
require "shellwords"
require "uri"

# Shared, independently testable release checks. Never interpolate credentials
# into shell commands, write them to the checkout, or include them in errors.
module FWBRelease
  TESTFLIGHT_GROUP = "FWB Client Beta".freeze
  VOICE_QA_REF = "refs/heads/codex/voice-workout-latest".freeze
  CLIENT_QA_REF = "refs/heads/codex/compact-workout-log-fix".freeze
  CLIENT_QA_GROUP = "FWB Client Ben Only".freeze
  CLIENT_QA_BUILD = "1216.1.0".freeze
  BENJAMIN_ONLY_BUILD = "1415.1.0".freeze
  BENJAMIN_ONLY_EMAIL_SHA256 = "7c5788f3adfdc409bca295091e737c4ebe75a24e99324b1ada62f39d3cf7c90f".freeze
  TESTFLIGHT_PROCESSING_TIMEOUT = 3_600
  APP_ID = "com.benjaminbenz.fwb".freeze
  TEAM_ID = "5Q4FU299QH".freeze
  APP_GROUP = "group.com.benjaminbenz.fwb".freeze
  MARKETING_VERSION = "100.33.1".freeze
  BASELINE_BUILD_NUMBER = "1172.1.0".freeze
  RELEASE_TARGET_NAMES = %w[FWBCoach FWBWatch FWBWidgets].freeze
  PROFILES = [
    {target: "FWBCoach", app_id: APP_ID, secret: "IOS_PROVISIONING_PROFILE_BASE64", filename: "app.mobileprovision", healthkit: true, app_group: true, push: true},
    {target: "FWBWatch", app_id: "#{APP_ID}.watchkitapp", secret: "IOS_WATCH_PROVISIONING_PROFILE_BASE64", filename: "watch.mobileprovision", healthkit: true, app_group: false, push: false},
    {target: "FWBWidgets", app_id: "#{APP_ID}.widgets", secret: "IOS_WIDGETS_PROVISIONING_PROFILE_BASE64", filename: "widgets.mobileprovision", healthkit: false, app_group: true, push: false}
  ].map(&:freeze).freeze
  REQUIRED = %w[
    ASC_KEY_ID ASC_ISSUER_ID ASC_PRIVATE_KEY_P8_BASE64
    IOS_DISTRIBUTION_P12_BASE64 IOS_DISTRIBUTION_P12_PASSWORD
    IOS_PROVISIONING_PROFILE_BASE64 IOS_WATCH_PROVISIONING_PROFILE_BASE64
    IOS_WIDGETS_PROVISIONING_PROFILE_BASE64 SENTRY_AUTH_TOKEN
    SENTRY_DSN SENTRY_ORG SENTRY_PROJECT
  ].freeze

  def self.validate_release_version!(project)
    RELEASE_TARGET_NAMES.each do |target_name|
      target = project.targets.find { |candidate| candidate.name == target_name }
      raise "Missing release target #{target_name}." unless target
      target.build_configurations.each do |configuration|
        settings = configuration.build_settings
        actual_version = settings["MARKETING_VERSION"].to_s
        actual_build = settings["CURRENT_PROJECT_VERSION"].to_s
        unless actual_version == MARKETING_VERSION && actual_build == BASELINE_BUILD_NUMBER
          raise "#{target_name} #{configuration.name} must remain #{MARKETING_VERSION} (#{BASELINE_BUILD_NUMBER}); " \
                "found #{actual_version} (#{actual_build}). Update the documented release baseline intentionally before archiving."
        end
      end
    end
    true
  end

  def self.testflight_distribution_options(build_number:, version:)
    {
      build_number: build_number,
      app_version: version,
      changelog: "Beta build #{build_number} from main.",
      skip_waiting_for_build_processing: false,
      distribute_external: true,
      groups: [TESTFLIGHT_GROUP],
      notify_external_testers: true,
      submit_beta_review: true,
      wait_processing_interval: 30,
      wait_processing_timeout_duration: TESTFLIGHT_PROCESSING_TIMEOUT
    }
  end

  def self.validate_configuration!(env = ENV)
    missing = REQUIRED.select { |name| env[name].to_s.strip.empty? }
    raise "Missing release configuration: #{missing.join(', ')}. See DEPLOYMENT.md." unless missing.empty?
    dsn = URI.parse(env.fetch("SENTRY_DSN"))
    unless dsn.scheme == "https" && dsn.host && dsn.user && dsn.path.match?(%r{\A/\d+\z}) && !dsn.password && !dsn.query && !dsn.fragment
      raise "SENTRY_DSN must be the project's HTTPS public DSN."
    end
    sentry_url = URI.parse(env.fetch("SENTRY_URL", "https://sentry.io"))
    raise "SENTRY_URL must use HTTPS." unless sentry_url.scheme == "https" && sentry_url.host && !sentry_url.userinfo
    %w[SENTRY_ORG SENTRY_PROJECT].each do |key|
      raise "#{key} must be a Sentry slug." unless env.fetch(key).match?(/\A[a-zA-Z0-9_-]+\z/)
    end
  rescue URI::InvalidURIError
    raise "Invalid Sentry URL configuration."
  end

  def self.require_private_main!(env = ENV, event = nil)
    raise "Release requires GitHub Actions." unless env["GITHUB_ACTIONS"] == "true"
    raise "Release requires main." unless env["GITHUB_REF"] == "refs/heads/main"
    unless %w[push workflow_dispatch].include?(env["GITHUB_EVENT_NAME"])
      raise "Release only runs for a push or manual dispatch."
    end
    require_private_repository!(env, event)
  end

  def self.require_private_voice_qa!(env = ENV, event = nil)
    raise "Voice QA upload requires GitHub Actions." unless env["GITHUB_ACTIONS"] == "true"
    raise "Voice QA upload requires the exact voice branch." unless env["GITHUB_REF"] == VOICE_QA_REF
    raise "Voice QA upload requires manual dispatch." unless env["GITHUB_EVENT_NAME"] == "workflow_dispatch"
    require_private_repository!(env, event)
  end

  def self.require_private_client_qa!(env = ENV, event = nil)
    raise "Client QA upload requires GitHub Actions." unless env["GITHUB_ACTIONS"] == "true"
    raise "Client QA upload requires the exact fix branch." unless env["GITHUB_REF"] == CLIENT_QA_REF
    raise "Client QA upload requires manual dispatch." unless env["GITHUB_EVENT_NAME"] == "workflow_dispatch"
    require_private_repository!(env, event)
  end

  def self.validate_source_commit!(env = ENV)
    expected = env.fetch("GITHUB_SHA")
    raise "Invalid GitHub source SHA." unless expected.match?(/\A[0-9a-f]{40}\z/)
    actual, status = Open3.capture2("git", "rev-parse", "HEAD")
    raise "Checkout differs from the dispatched source commit." unless status.success? && actual.strip == expected
    true
  end

  def self.require_private_repository!(env, event)
    event ||= JSON.parse(File.read(env.fetch("GITHUB_EVENT_PATH")))
    raise "Release requires a private repository." unless event.dig("repository", "private") == true
    # Re-check current visibility, rather than trusting a possibly queued event.
    repository = env.fetch("GITHUB_REPOSITORY")
    raise "Client releases only run from fitnessgayz/fwb-ios." unless repository == "fitnessgayz/fwb-ios"
    raise "Invalid GitHub repository." unless repository.match?(%r{\A[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\z})
    uri = URI("https://api.github.com/repos/#{repository}")
    request = Net::HTTP::Get.new(uri)
    request["Authorization"] = "Bearer #{env.fetch('GH_TOKEN')}"
    request["Accept"] = "application/vnd.github+json"
    request["X-GitHub-Api-Version"] = "2022-11-28"
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 30) { |http| http.request(request) }
    unless response.is_a?(Net::HTTPSuccess) && JSON.parse(response.body)["private"] == true
      raise "GitHub could not confirm this repository is private; release stopped."
    end
  end

  def self.build_ordinal(value)
    parts = value.to_s.split(".")
    unless (1..3).cover?(parts.length) && parts.all? { |part| part.match?(/\A\d+\z/) }
      raise "App Store Connect returned an unsupported build number."
    end
    parts = parts.map(&:to_i)
    parts << 0 while parts.length < 3
    raise "Build number exceeds Apple's component limits." unless parts[0] <= 9999 && parts[1..2].all? { |part| part <= 99 }
    parts[0] * 10_000 + parts[1] * 100 + parts[2]
  end

  def self.next_build_number(latest:, run_number:, run_attempt:)
    run = Integer(run_number)
    attempt = Integer(run_attempt)
    raise "Invalid GitHub run number or attempt." unless (1..8_999).cover?(run) && (1..99).cover?(attempt)
    # Apple requires bundle versions to be unique across version trains. Give
    # every workflow run a monotonic, collision-free first component, while the
    # ASC comparison also accommodates manual releases and legacy numbering.
    ordinal = [(1_000 + run) * 10_000 + attempt * 100, build_ordinal(latest) + 1].max
    raise "Build number space exhausted; update the release numbering strategy." if ordinal > 99_999_999
    [ordinal / 10_000, (ordinal / 100) % 100, ordinal % 100].join(".")
  end

  def self.validate_expected_client_build!(expected)
    unless expected.is_a?(String) && expected.match?(/\A[1-9]\d{0,3}\.(?:0|[1-9]\d?)\.(?:0|[1-9]\d?)\z/)
      raise "Client QA upload requires an explicit exact TestFlight build triplet."
    end
    expected
  end

  def self.require_first_client_qa_attempt!(attempt)
    raise "Exact client QA upload only runs on the first attempt; do not rerun." unless attempt == "1"
    true
  end

  def self.allocate_exact_client_build!(expected:, existing_builds:)
    requested = validate_expected_client_build!(expected)
    requested_ordinal = build_ordinal(requested)
    raise "Client QA upload stopped: App Store Connect returned no known build numbers." if existing_builds.empty?
    known_ordinals = existing_builds.map do |number|
      ordinal = build_ordinal(number)
      raise "Client QA upload stopped: App Store Connect returned a zero build number." if ordinal.zero?
      ordinal
    end
    if known_ordinals.max >= requested_ordinal
      raise "Client QA upload stopped: build #{requested} is not newer than all known App Store Connect builds."
    end
    requested
  end

  def self.decode_secret!(env, name, path)
    bytes = Base64.strict_decode64(env.fetch(name).gsub(/\s/, ""))
    raise ArgumentError if bytes.empty?
    File.write(path, bytes, mode: "wb", perm: 0o600)
    path
  rescue ArgumentError
    raise "#{name} must contain valid base64 data."
  end

  def self.command!(*args)
    output, _errors, status = Open3.capture3(*args)
    raise "Release command failed: #{File.basename(args.first)}. Check signing credentials and DEPLOYMENT.md." unless status.success?
    output
  end

  class Signing
    attr_reader :keychain, :profile_uuids, :identity, :api_key_path

    def initialize(directory, env = ENV)
      @directory, @env = directory, env
      @keychain = File.join(directory, "release.keychain-db")
      @old_keychains = nil
      @profile_paths = []
      @profile_uuids = {}
      FileUtils.mkdir_p(directory, mode: 0o700)
    end

    def prepare!
      require "plist"
      @api_key_path = FWBRelease.decode_secret!(@env, "ASC_PRIVATE_KEY_P8_BASE64", File.join(@directory, "AuthKey.p8"))
      private_key = OpenSSL::PKey.read(File.read(@api_key_path))
      raise "ASC_PRIVATE_KEY_P8_BASE64 must be an EC private key." unless private_key.is_a?(OpenSSL::PKey::EC) && private_key.private?
      p12 = FWBRelease.decode_secret!(@env, "IOS_DISTRIBUTION_P12_BASE64", File.join(@directory, "distribution.p12"))
      profiles = PROFILES.map do |spec|
        path = FWBRelease.decode_secret!(@env, spec.fetch(:secret), File.join(@directory, spec.fetch(:filename)))
        profile = Plist.parse_xml(FWBRelease.command!("security", "cms", "-D", "-i", path))
        validate_profile!(profile, spec)
        @profile_uuids[spec.fetch(:app_id)] = profile.fetch("UUID")
        {path: path, profile: profile}
      end
      raise "Each app target must have a distinct provisioning profile." unless @profile_uuids.values.uniq.length == PROFILES.length
      # Import into a temporary keychain and give codesign access without any
      # interactive prompt. The user's/runner's default keychain is unchanged.
      password = SecureRandom.hex(32)
      @old_keychains = Shellwords.split(FWBRelease.command!("security", "list-keychains", "-d", "user"))
      write_manifest("old-keychains.json", @old_keychains)
      FWBRelease.command!("security", "create-keychain", "-p", password, @keychain)
      FWBRelease.command!("security", "set-keychain-settings", "-lut", "7200", @keychain)
      FWBRelease.command!("security", "unlock-keychain", "-p", password, @keychain)
      FWBRelease.command!("security", "list-keychains", "-d", "user", "-s", @keychain, *@old_keychains)
      FWBRelease.command!("security", "import", p12, "-k", @keychain, "-P", @env.fetch("IOS_DISTRIBUTION_P12_PASSWORD"), "-T", "/usr/bin/codesign", "-T", "/usr/bin/security")
      FWBRelease.command!("security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", password, @keychain)
      identities = FWBRelease.command!("security", "find-identity", "-v", "-p", "codesigning", @keychain)
      @identity = matching_identity!(identities, profiles.map { |entry| entry.fetch(:profile) })
      # Xcode 16+ uses UserData; the legacy directory supports earlier tooling.
      profiles.each do |entry|
        ["Library/Developer/Xcode/UserData/Provisioning Profiles", "Library/MobileDevice/Provisioning Profiles"].each do |subdir|
          destination = File.join(Dir.home, subdir, "#{entry.fetch(:profile).fetch('UUID')}.mobileprovision")
          raise "Unexpected pre-existing CI provisioning profile." if File.exist?(destination)
          FileUtils.mkdir_p(File.dirname(destination))
          @profile_paths << destination
          # Record ownership before copying so cancellation also removes a partial copy.
          write_manifest("installed-profiles.json", @profile_paths)
          FileUtils.cp(entry.fetch(:path), destination)
          File.chmod(0o600, destination)
        end
      end
    rescue OpenSSL::PKey::PKeyError
      raise "ASC_PRIVATE_KEY_P8_BASE64 is not a valid private key."
    end

    def validate_profile!(profile, spec = PROFILES.first)
      unless profile.is_a?(Hash) && profile.fetch("TeamIdentifier", []).include?(TEAM_ID)
        raise "Provisioning profile belongs to the wrong Apple Developer team."
      end
      entitlements = profile.fetch("Entitlements", {})
      unless entitlements["application-identifier"] == "#{TEAM_ID}.#{spec.fetch(:app_id)}"
        raise "Provisioning profile does not match the #{spec.fetch(:target)} app identifier."
      end
      if profile.key?("ProvisionedDevices") || profile["ProvisionsAllDevices"] || entitlements["get-task-allow"] != false
        raise "Use an App Store Connect distribution profile, not a development or ad hoc profile."
      end
      if spec.fetch(:healthkit) && entitlements["com.apple.developer.healthkit"] != true
        raise "The distribution profile must enable HealthKit for #{spec.fetch(:target)}."
      end
      if spec.fetch(:app_group) && !Array(entitlements["com.apple.security.application-groups"]).include?(APP_GROUP)
        raise "The distribution profile must enable the FWB App Group for #{spec.fetch(:target)}."
      end
      if spec.fetch(:push) && entitlements["aps-environment"] != "production"
        raise "The distribution profile must enable production Push Notifications for #{spec.fetch(:target)}."
      end
      expiration = profile["ExpirationDate"]
      expiration = expiration.to_time if expiration.respond_to?(:to_time)
      raise "Provisioning profile has expired or has an invalid expiry date." unless expiration.is_a?(Time) && expiration > Time.now
      raise "Invalid provisioning profile UUID." unless profile["UUID"].is_a?(String) && profile["UUID"].match?(/\A[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\z/)
      unless profile["DeveloperCertificates"].is_a?(Array) && !profile["DeveloperCertificates"].empty?
        raise "Provisioning profile has no distribution certificate."
      end
    end

    def matching_identity!(identities, profiles)
      hashes = profiles.map do |profile|
        profile.fetch("DeveloperCertificates").map { |cert| OpenSSL::Digest::SHA1.hexdigest(cert.respond_to?(:string) ? cert.string : cert).upcase }
      end
      identity = identities.scan(/([0-9A-F]{40}) "Apple Distribution:[^"]+"/).flatten.find do |hash|
        hashes.all? { |allowed| allowed.include?(hash) }
      end
      raise "The P12 must contain one Apple Distribution private key matching all three profiles." unless identity
      identity
    end

    # Never place app profiles in command-line settings: those also reach package
    # resource bundles. Remove conditional overrides so an old device profile
    # cannot win over the newly imported profile on a regenerated release.
    def configure_project!(project)
      configurations = PROFILES.map do |spec|
        target = project.targets.find { |candidate| candidate.name == spec.fetch(:target) }
        config = target&.build_configurations&.find { |candidate| candidate.name == "Release" }
        raise "Missing Release configuration for #{spec.fetch(:target)}." unless config
        [spec, config]
      end
      configurations.each do |spec, config|
        settings = config.build_settings
        settings.delete_if { |key, _| key.match?(/\A(?:CODE_SIGN_STYLE|CODE_SIGN_IDENTITY|DEVELOPMENT_TEAM|PROVISIONING_PROFILE(?:_SPECIFIER)?)(?:\[.*\])?\z/) }
        settings.merge!(
          "CODE_SIGN_STYLE" => "Manual", "CODE_SIGN_IDENTITY" => identity,
          "DEVELOPMENT_TEAM" => TEAM_ID,
          "PROVISIONING_PROFILE_SPECIFIER" => profile_uuids.fetch(spec.fetch(:app_id))
        )
      end
    end

    def cleanup
      primary_failure = $!
      failures = []
      @profile_paths.each do |path|
        begin
          File.delete(path) if File.exist?(path)
        rescue SystemCallError
          failures << "removing an installed profile"
        end
      end
      commands = []
      commands << ["restoring the keychain search list", ["security", "list-keychains", "-d", "user", "-s", *@old_keychains]] if @old_keychains
      commands << ["deleting the temporary keychain", ["security", "delete-keychain", @keychain]] if File.exist?(@keychain)
      commands.each do |label, arguments|
        begin
          _output, _errors, status = Open3.capture3(*arguments)
          failures << label unless status.success?
        rescue SystemCallError
          failures << label
        end
      end
      # The always() shell cleanup needs these manifests to retry a failed
      # restore/delete. Never erase that ownership information on a failure.
      if failures.empty?
        begin
          FileUtils.remove_entry(@directory) if File.exist?(@directory)
        rescue SystemCallError
          failures << "removing staged signing files"
        end
      end
      return true if failures.empty?
      message = "Signing cleanup incomplete: #{failures.uniq.join(', ')}. Retained cleanup state for retry."
      if primary_failure
        warn message
        false
      else
        raise message
      end
    end

    private

    def write_manifest(name, contents)
      path = File.join(@directory, name)
      temporary_path = "#{path}.tmp"
      File.write(temporary_path, JSON.generate(contents), mode: "w", perm: 0o600)
      File.rename(temporary_path, path)
    end
  end
end
