require "minitest/autorun"
require "minitest/mock"
require "tmpdir"
require "plist"
require_relative "release_support"

class ReleaseSupportTest < Minitest::Test
  def test_release_targets_use_authoritative_version_baseline
    configuration = Struct.new(:name, :build_settings)
    target = Struct.new(:name, :build_configurations)
    settings = {
      "MARKETING_VERSION" => FWBRelease::MARKETING_VERSION,
      "CURRENT_PROJECT_VERSION" => FWBRelease::BASELINE_BUILD_NUMBER
    }
    targets = FWBRelease::RELEASE_TARGET_NAMES.map do |name|
      target.new(name, [configuration.new("Debug", settings.dup), configuration.new("Release", settings.dup)])
    end
    project = Struct.new(:targets).new(targets)
    assert FWBRelease.validate_release_version!(project)

    targets.first.build_configurations.last.build_settings["CURRENT_PROJECT_VERSION"] = "8"
    error = assert_raises(RuntimeError) { FWBRelease.validate_release_version!(project) }
    assert_includes error.message, "100.33.1 (1172.1.0)"
  end

  def test_next_build_advances_from_confirmed_testflight_baseline
    assert_equal "1172.1.1", FWBRelease.next_build_number(latest: "1172.1.0", run_number: 1, run_attempt: 1)
  end

  def test_client_and_coach_release_targets_are_separate
    assert_equal "com.benjaminbenz.fwb", FWBRelease::APP_ID
    assert_equal "group.com.benjaminbenz.fwb", FWBRelease::APP_GROUP
    assert_equal %w[com.benjaminbenz.fwb com.benjaminbenz.fwb.watchkitapp com.benjaminbenz.fwb.widgets], FWBRelease::PROFILES.map { |spec| spec.fetch(:app_id) }
    lane = File.read(File.expand_path("Fastfile", __dir__))
    assert_includes lane, 'app.id == "6818409888"'
  end

  def test_client_release_guard_rejects_another_private_repository
    env = {"GITHUB_ACTIONS" => "true", "GITHUB_REF" => "refs/heads/main", "GITHUB_EVENT_NAME" => "workflow_dispatch", "GITHUB_REPOSITORY" => "fitnessgayz/benjaminbenz"}
    assert_raises(RuntimeError) { FWBRelease.require_private_main!(env, {"repository" => {"private" => true}}) }
  end
  def test_app_bundle_version_uses_release_build_setting
    info_plist = File.read(File.expand_path("../FWBCoach/Info.plist", __dir__))
    assert_match %r{<key>CFBundleVersion</key>\s*<string>\$\(CURRENT_PROJECT_VERSION\)</string>}, info_plist
  end

  def test_external_testflight_distribution_notifies_testers
    assert_equal "FWB Client Beta", FWBRelease::TESTFLIGHT_GROUP
    assert_equal 3_600, FWBRelease::TESTFLIGHT_PROCESSING_TIMEOUT
    assert_equal(
      {
        build_number: "100.42.1",
        app_version: "1.0.1",
        changelog: "Beta build 100.42.1 from main.",
        skip_waiting_for_build_processing: false,
        distribute_external: true,
        groups: ["FWB Client Beta"],
        notify_external_testers: true,
        submit_beta_review: true,
        wait_processing_interval: 30,
        wait_processing_timeout_duration: 3_600
      },
      FWBRelease.testflight_distribution_options(build_number: "100.42.1", version: "1.0.1")
    )
  end

  def test_first_ci_build_exceeds_existing_build_eight
    assert_equal "1001.1.0", FWBRelease.next_build_number(latest: 8, run_number: 1, run_attempt: 1)
  end

  def test_retry_is_distinct_before_apple_finishes_processing
    assert_equal "1001.2.0", FWBRelease.next_build_number(latest: 8, run_number: 1, run_attempt: 2)
  end

  def test_remote_manual_release_takes_precedence
    assert_equal "1500.4.10", FWBRelease.next_build_number(latest: "1500.4.9", run_number: 1, run_attempt: 1)
  end

  def test_number_rolls_over_without_exceeding_component_limits
    assert_equal "1501.0.0", FWBRelease.next_build_number(latest: "1500.99.99", run_number: 1, run_attempt: 1)
  end

  def test_maximum_and_malformed_build_numbers_stop_release
    ["9999.99.99", "10.beta", "1.100.2"].each do |latest|
      assert_raises(RuntimeError) { FWBRelease.next_build_number(latest: latest, run_number: 1, run_attempt: 1) }
    end
  end

  def test_invalid_run_attempt_is_rejected
    assert_raises(RuntimeError) { FWBRelease.next_build_number(latest: 8, run_number: 1, run_attempt: 100) }
    assert_raises(RuntimeError) { FWBRelease.next_build_number(latest: 8, run_number: 9_000, run_attempt: 1) }
  end

  def test_missing_configuration_lists_names_without_values
    error = assert_raises(RuntimeError) { FWBRelease.validate_configuration!({"ASC_KEY_ID" => "a-sensitive-value"}) }
    assert_includes error.message, "ASC_ISSUER_ID"
    refute_includes error.message, "a-sensitive-value"
  end

  def test_dsn_and_endpoint_validation_rejects_unsupported_urls
    env = FWBRelease::REQUIRED.to_h { |key| [key, "configured"] }
    env["SENTRY_DSN"] = "https://public-key@ingest.sentry.io/123"
    FWBRelease.validate_configuration!(env)
    %w[http://key@ingest.sentry.io/123 https://key@ingest.sentry.io/123?secret=value https://key@ingest.sentry.io/123#fragment].each do |dsn|
      assert_raises(RuntimeError) { FWBRelease.validate_configuration!(env.merge("SENTRY_DSN" => dsn)) }
    end
    assert_raises(RuntimeError) { FWBRelease.validate_configuration!(env.merge("SENTRY_URL" => "http://sentry.io")) }
  end

  def test_private_branch_guard_rejects_public_repository_without_network
    env = {"GITHUB_ACTIONS" => "true", "GITHUB_REF" => "refs/heads/main", "GITHUB_EVENT_NAME" => "workflow_dispatch"}
    error = assert_raises(RuntimeError) { FWBRelease.require_private_main!(env, {"repository" => {"private" => false}}) }
    assert_includes error.message, "private repository"
  end

  def test_branch_guard_rejects_manual_dispatch_from_another_branch
    env = {"GITHUB_ACTIONS" => "true", "GITHUB_REF" => "refs/heads/feature", "GITHUB_EVENT_NAME" => "workflow_dispatch"}
    assert_raises(RuntimeError) { FWBRelease.require_private_main!(env, {"repository" => {"private" => true}}) }
  end

  def test_voice_qa_upload_requires_manual_dispatch_of_exact_private_branch
    env = {
      "GITHUB_ACTIONS" => "true", "GITHUB_REF" => FWBRelease::VOICE_QA_REF,
      "GITHUB_EVENT_NAME" => "workflow_dispatch", "GITHUB_REPOSITORY" => "fitnessgayz/fwb-ios"
    }
    private_event = {"repository" => {"private" => true}}
    assert_raises(RuntimeError) { FWBRelease.require_private_voice_qa!(env.merge("GITHUB_REF" => "refs/heads/main"), private_event) }
    assert_raises(RuntimeError) { FWBRelease.require_private_voice_qa!(env.merge("GITHUB_EVENT_NAME" => "push"), private_event) }
    assert_raises(RuntimeError) { FWBRelease.require_private_voice_qa!(env, {"repository" => {"private" => false}}) }
    assert_raises(RuntimeError) { FWBRelease.require_private_voice_qa!(env.merge("GITHUB_REPOSITORY" => "other/repo"), private_event) }
  end

  def test_client_qa_upload_requires_manual_dispatch_of_exact_private_branch
    env = {
      "GITHUB_ACTIONS" => "true", "GITHUB_REF" => FWBRelease::CLIENT_QA_REF,
      "GITHUB_EVENT_NAME" => "workflow_dispatch", "GITHUB_REPOSITORY" => "fitnessgayz/fwb-ios"
    }
    private_event = {"repository" => {"private" => true}}
    assert_raises(RuntimeError) { FWBRelease.require_private_client_qa!(env.merge("GITHUB_REF" => "refs/heads/main"), private_event) }
    assert_raises(RuntimeError) { FWBRelease.require_private_client_qa!(env.merge("GITHUB_EVENT_NAME" => "push"), private_event) }
    assert_raises(RuntimeError) { FWBRelease.require_private_client_qa!(env, {"repository" => {"private" => false}}) }
    assert_raises(RuntimeError) { FWBRelease.require_private_client_qa!(env.merge("GITHUB_REPOSITORY" => "other/repo"), private_event) }
  end

  def test_expected_client_build_denies_missing_or_noncanonical_triplets
    [nil, "", "1356.1", "1356.1.0 ", "0135.1.0", "1356.01.0", "1356.1.000", "1356.100.0", "10000.1.0", "0.1.0"].each do |value|
      assert_raises(RuntimeError) { FWBRelease.validate_expected_client_build!(value) }
    end
    assert_equal "1356.1.0", FWBRelease.validate_expected_client_build!("1356.1.0")
  end

  def test_exact_client_build_only_allows_first_attempt
    assert FWBRelease.require_first_client_qa_attempt!("1")
    [nil, "", "0", "2", "3", "01"].each do |attempt|
      assert_raises(RuntimeError) { FWBRelease.require_first_client_qa_attempt!(attempt) }
    end
  end

  def test_exact_client_build_is_independent_of_the_workflow_run_number
    expected = "1356.1.0"
    assert_equal "1357.1.0", FWBRelease.next_build_number(latest: "1355.1.0", run_number: 357, run_attempt: 1)
    assert_equal expected, FWBRelease.allocate_exact_client_build!(
      expected: expected, existing_builds: ["1348.1.0", "1355.1.0", "1000"]
    )
  end

  def test_exact_client_build_rejects_equal_newer_or_unknown_results
    expected = "1356.1.0"
    [["1355.1.0", "1356.1.0"], ["1356.1"], ["1356.1.1"], ["1357"], [nil], ["bad"], [], ["0"], ["1355.1.0", "0.0.0"]].each do |known|
      assert_raises(RuntimeError) { FWBRelease.allocate_exact_client_build!(expected: expected, existing_builds: known) }
    end
  end

  def test_expected_client_build_is_only_enforced_on_client_qa_upload_and_rechecked_after_archive
    lane = File.read(File.expand_path("Fastfile", __dir__))
    assert_match(/lane :client_qa do.*?validate_expected_client_build!.*?require_first_client_qa_attempt!.*?archive_and_upload_client\(upload_only: true, expected_build: expected_build\)/m, lane)
    assert_match(/exact_client_upload = upload_only && ENV\["GITHUB_REF"\] == FWBRelease::CLIENT_QA_REF.*?allocate_exact_client_build!.*?build_app\(/m, lane)
    assert_match(/build_app\(.*?if exact_client_upload.*?allocate_exact_client_build!.*?upload_to_testflight\(.*?skip_submission: true/m, lane)
    assert_match(/get_build_uploads\(\s*app_id: app.id, filter: \{ platform: "IOS" \}\s*\).all_pages.flat_map\(&:to_models\)/m, lane)
    assert_match(/builds = app.get_builds.*?uploads.empty\? \|\| builds.empty\?.*?uploads.map\(&:cf_build_version\) \+ builds.map\(&:version\)/m, lane)
    workflow = File.read(File.expand_path("../../.github/workflows/ios.yml", __dir__))
    assert_match(/expected_client_build:.*?required: false\s+type: string/m, workflow)
    assert_match(/EXPECTED_CLIENT_BUILD: \$\{\{ inputs\.expected_client_build \}\}/, workflow)
  end

  def test_existing_client_qa_build_is_distributed_only_to_approved_group
    assert_equal "1216.1.0", FWBRelease::CLIENT_QA_BUILD
    assert_equal "FWB Client Ben Only", FWBRelease::CLIENT_QA_GROUP
    lane = File.read(File.expand_path("Fastfile", __dir__))
    assert_match(/lane :distribute_client_qa do.*?require_private_client_qa!.*?distribute_only: true/m, lane)
    assert_match(/lane :distribute_client_qa do.*?app_platform: "ios".*?distribute_only: true/m, lane)
    assert_match(/lane :distribute_client_qa do.*?groups: \[FWBRelease::CLIENT_QA_GROUP\]/m, lane)
    workflow = File.read(File.expand_path("../../.github/workflows/ios.yml", __dir__))
    assert_match(/distribute_client_qa:.*?github\.ref == 'refs\/heads\/codex\/compact-workout-log-fix'.*?inputs\.qa_action == 'distribute'/m, workflow)
  end

  def test_upload_uses_the_dispatched_checkout
    actual, status = Open3.capture2("git", "rev-parse", "HEAD")
    assert status.success?
    assert FWBRelease.validate_source_commit!({"GITHUB_SHA" => actual.strip})
    assert_raises(RuntimeError) { FWBRelease.validate_source_commit!({"GITHUB_SHA" => "0" * 40}) }
  end

  def test_voice_qa_lane_uploads_without_distributing
    lane = File.read(File.expand_path("Fastfile", __dir__))
    assert_match(/lane :voice_qa do.*?archive_and_upload_client\(upload_only: true\)/m, lane)
    assert_match(/if upload_only.*?skip_submission: true,.*?notify_external_testers: false,.*?distribute_external: false/m, lane)
  end

  def test_push_to_main_passes_event_guard
    env = {"GITHUB_ACTIONS" => "true", "GITHUB_REF" => "refs/heads/main", "GITHUB_EVENT_NAME" => "push"}
    error = assert_raises(RuntimeError) { FWBRelease.require_private_main!(env, {"repository" => {"private" => false}}) }
    assert_includes error.message, "private repository"
  end

  def test_pull_request_cannot_release
    env = {"GITHUB_ACTIONS" => "true", "GITHUB_REF" => "refs/heads/main", "GITHUB_EVENT_NAME" => "pull_request"}
    assert_raises(RuntimeError) { FWBRelease.require_private_main!(env, {"repository" => {"private" => true}}) }
  end

  def test_base64_credentials_are_private_and_invalid_values_are_not_echoed
    Dir.mktmpdir do |dir|
      path = File.join(dir, "key")
      FWBRelease.decode_secret!({"KEY" => Base64.strict_encode64("private-value")}, "KEY", path)
      assert_equal 0o600, File.stat(path).mode & 0o777
      assert_equal "private-value", File.read(path)
      error = assert_raises(RuntimeError) { FWBRelease.decode_secret!({"KEY" => "invalid-private-value"}, "KEY", path) }
      refute_includes error.message, "invalid-private-value"
    end
  end

  def test_profile_must_match_app_store_team_app_and_healthkit
    profile = profile_for(FWBRelease::PROFILES.first)
    Dir.mktmpdir do |dir|
      signing = FWBRelease::Signing.new(File.join(dir, "signing"), {})
      signing.validate_profile!(profile)
      assert_raises(RuntimeError) { signing.validate_profile!(profile.merge("TeamIdentifier" => ["WRONGTEAM"])) }
      assert_raises(RuntimeError) { signing.validate_profile!(profile.merge("ExpirationDate" => Time.now - 1)) }
      assert_raises(RuntimeError) { signing.validate_profile!(profile.merge("ProvisionedDevices" => ["device-id"])) }
      ["application-identifier", "get-task-allow", "com.apple.developer.healthkit", "com.apple.security.application-groups", "aps-environment"].each do |key|
        entitlements = profile.fetch("Entitlements").reject { |name, _| name == key }
        assert_raises(RuntimeError) { signing.validate_profile!(profile.merge("Entitlements" => entitlements)) }
      end
      signing.cleanup
    end
  end

  def test_all_three_profile_secrets_are_required
    env = FWBRelease::REQUIRED.to_h { |key| [key, "configured"] }
    env["SENTRY_DSN"] = "https://public-key@ingest.sentry.io/123"
    FWBRelease::PROFILES.each do |spec|
      error = assert_raises(RuntimeError) do
        FWBRelease.validate_configuration!(env.reject { |key, _| key == spec.fetch(:secret) })
      end
      assert_includes error.message, spec.fetch(:secret)
    end
  end

  def test_each_target_requires_its_exact_capabilities_and_bundle_id
    with_signing do |signing|
      FWBRelease::PROFILES.each do |spec|
        profile = profile_for(spec)
        signing.validate_profile!(profile, spec)
        ["com.apple.developer.healthkit", "com.apple.security.application-groups", "aps-environment"].each do |key|
          entitlements = profile.fetch("Entitlements").reject { |name, _| name == key }
          next if entitlements == profile.fetch("Entitlements")
          assert_raises(RuntimeError) { signing.validate_profile!(profile.merge("Entitlements" => entitlements), spec) }
        end
        other = FWBRelease::PROFILES.find { |item| item != spec }
        assert_raises(RuntimeError) { signing.validate_profile!(profile_for(other), spec) }
      end
    end
  end

  def test_wrong_app_group_does_not_satisfy_main_or_widget_profile
    with_signing do |signing|
      FWBRelease::PROFILES.select { |spec| spec.fetch(:app_group) }.each do |spec|
        profile = profile_for(spec)
        profile.fetch("Entitlements")["com.apple.security.application-groups"] = ["group.other.app"]
        assert_raises(RuntimeError) { signing.validate_profile!(profile, spec) }
      end
    end
  end

  def test_every_profile_rejects_invalid_distribution_metadata
    with_signing do |signing|
      FWBRelease::PROFILES.each do |spec|
        profile = profile_for(spec)
        [
          {"TeamIdentifier" => ["WRONGTEAM"]}, {"ExpirationDate" => Time.now - 1},
          {"ExpirationDate" => nil}, {"ProvisionedDevices" => []},
          {"ProvisionsAllDevices" => true}, {"UUID" => "../unsafe"},
          {"UUID" => "-" * 36}, {"DeveloperCertificates" => []}
        ].each do |invalid|
          assert_raises(RuntimeError) { signing.validate_profile!(profile.merge(invalid), spec) }
        end
      end
    end
  end

  def test_imported_distribution_identity_must_match_every_profile
    with_signing do |signing|
      profiles = FWBRelease::PROFILES.map { |spec| profile_for(spec) }
      hash = OpenSSL::Digest::SHA1.hexdigest("shared-certificate").upcase
      identities = "1) #{hash} \"Apple Distribution: FWB (#{FWBRelease::TEAM_ID})\"\n"
      assert_equal hash, signing.matching_identity!(identities, profiles)
      profiles.last["DeveloperCertificates"] = ["different-certificate"]
      assert_raises(RuntimeError) { signing.matching_identity!(identities, profiles) }
      assert_raises(RuntimeError) { signing.matching_identity!(identities.sub("Apple Distribution:", "Apple Development:"), profiles) }
      assert_raises(RuntimeError) { signing.matching_identity!("0 valid identities found", profiles) }
    end
  end

  def test_signing_is_scoped_to_release_targets_and_removes_stale_conditional_profiles
    with_signing do |signing|
      configuration = Struct.new(:name, :build_settings)
      target = Struct.new(:name, :build_configurations)
      original = {
        "CODE_SIGN_STYLE" => "Automatic", "PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*]" => "old-profile",
        "PROVISIONING_PROFILE" => "old-profile", "CODE_SIGN_IDENTITY[sdk=iphoneos*]" => "old-certificate",
        "OTHER_LDFLAGS" => "$(inherited)"
      }
      targets = (FWBRelease::PROFILES.map { |spec| spec.fetch(:target) } + ["PackageResourceBundle"]).map do |name|
        target.new(name, [configuration.new("Debug", original.dup), configuration.new("Release", original.dup)])
      end
      uuids = FWBRelease::PROFILES.to_h { |spec| [spec.fetch(:app_id), profile_for(spec).fetch("UUID")] }
      signing.instance_variable_set(:@profile_uuids, uuids)
      signing.instance_variable_set(:@identity, "distribution-identity")
      signing.configure_project!(Struct.new(:targets).new(targets))
      targets.each do |item|
        assert_equal original, item.build_configurations.first.build_settings
        settings = item.build_configurations.last.build_settings
        spec = FWBRelease::PROFILES.find { |entry| entry.fetch(:target) == item.name }
        unless spec
          assert_equal original, settings
          next
        end
        assert_equal "Manual", settings["CODE_SIGN_STYLE"]
        assert_equal "distribution-identity", settings["CODE_SIGN_IDENTITY"]
        assert_equal FWBRelease::TEAM_ID, settings["DEVELOPMENT_TEAM"]
        assert_equal uuids.fetch(spec.fetch(:app_id)), settings["PROVISIONING_PROFILE_SPECIFIER"]
        assert_equal "$(inherited)", settings["OTHER_LDFLAGS"]
        refute settings.key?("PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*]")
        refute settings.key?("PROVISIONING_PROFILE")
        refute settings.key?("CODE_SIGN_IDENTITY[sdk=iphoneos*]")
      end
    end
  end

  def test_missing_target_stops_release_before_signing_settings_change
    with_signing do |signing|
      config = Struct.new(:name, :build_settings).new("Release", {"CODE_SIGN_STYLE" => "Automatic"})
      target = Struct.new(:name, :build_configurations).new("FWBCoach", [config])
      project = Struct.new(:targets).new([target])
      assert_raises(RuntimeError) { signing.configure_project!(project) }
      assert_equal({"CODE_SIGN_STYLE" => "Automatic"}, config.build_settings)
    end
  end

  def test_prepare_installs_all_profiles_and_cleanup_restores_search_list
    with_prepared_fixture do |signing, directory, commands|
      signing.prepare!
      assert_equal FWBRelease::PROFILES.map { |spec| spec.fetch(:app_id) }.sort, signing.profile_uuids.keys.sort
      paths = JSON.parse(File.read(File.join(directory, "signing", "installed-profiles.json")))
      assert_equal 6, paths.length
      paths.each { |path| assert_equal 0o600, File.stat(path).mode & 0o777 }
      assert_equal ["/fixture/login.keychain-db"], JSON.parse(File.read(File.join(directory, "signing", "old-keychains.json")))
      signing.cleanup
      paths.each { |path| refute File.exist?(path) }
      refute File.exist?(File.join(directory, "signing"))
      assert commands.any? { |args| args == ["security", "list-keychains", "-d", "user", "-s", "/fixture/login.keychain-db"] }
    end
  end

  def test_prepare_failure_cleans_only_profiles_created_by_this_run
    with_prepared_fixture do |signing, directory, _commands|
      widgets_uuid = profile_for(FWBRelease::PROFILES.last).fetch("UUID")
      existing = File.join(directory, "Library/Developer/Xcode/UserData/Provisioning Profiles", "#{widgets_uuid}.mobileprovision")
      FileUtils.mkdir_p(File.dirname(existing))
      File.write(existing, "pre-existing-profile")
      assert_raises(RuntimeError) { signing.prepare! }
      paths = JSON.parse(File.read(File.join(directory, "signing", "installed-profiles.json")))
      assert_equal 4, paths.length
      signing.cleanup
      paths.each { |path| refute File.exist?(path) }
      assert_equal "pre-existing-profile", File.read(existing)
      refute File.exist?(File.join(directory, "signing"))
    end
  end

  def test_cleanup_failures_preserve_retry_state_and_attempt_every_security_operation
    with_prepared_fixture do |signing, directory, commands, failing_cleanup|
      signing.prepare!
      failing_cleanup.concat(["list-keychains", "delete-keychain"])
      before = commands.length
      error = assert_raises(RuntimeError) { signing.cleanup }
      assert_includes error.message, "restoring the keychain search list"
      assert_includes error.message, "deleting the temporary keychain"
      refute_includes error.message, "fixture-sensitive-error"
      assert_equal ["list-keychains", "delete-keychain"], commands.drop(before).map { |args| args[1] }
      staging = File.join(directory, "signing")
      assert File.exist?(File.join(staging, "release.keychain-db"))
      assert_equal ["/fixture/login.keychain-db"], JSON.parse(File.read(File.join(staging, "old-keychains.json")))
      assert_equal 6, JSON.parse(File.read(File.join(staging, "installed-profiles.json"))).length
      failing_cleanup.clear
      assert signing.cleanup
      refute File.exist?(staging)
    end
  end

  def test_cleanup_failure_never_replaces_the_original_release_error
    with_prepared_fixture do |signing, directory, _commands, failing_cleanup|
      signing.prepare!
      failing_cleanup << "list-keychains"
      original = RuntimeError.new("Original archive failure")
      _stdout, stderr = capture_io do
        actual = assert_raises(RuntimeError) do
          begin
            raise original
          ensure
            signing.cleanup
          end
        end
        assert_same original, actual
      end
      assert_includes stderr, "Signing cleanup incomplete"
      refute_includes stderr, "fixture-sensitive-error"
      assert File.exist?(File.join(directory, "signing", "old-keychains.json"))
      failing_cleanup.clear
    end
  end

  def test_shell_fallback_retains_failed_cleanup_state_and_can_retry
    script = File.expand_path("../../scripts/ios/cleanup-release.sh", __dir__)
    Dir.mktmpdir do |directory|
      staging = File.join(directory, "fwb-signing")
      workspace = File.join(directory, "workspace")
      build = File.join(workspace, "FWB-iOS-App", "build")
      bin = File.join(directory, "bin")
      [staging, build, bin].each { |path| FileUtils.mkdir_p(path) }
      manifest = File.join(staging, "old-keychains.json")
      File.write(manifest, JSON.generate(["/fixture/login.keychain-db"]))
      File.write(File.join(staging, "release.keychain-db"), "fixture-keychain")
      env = {"GITHUB_ACTIONS" => "true", "RUNNER_TEMP" => directory, "GITHUB_WORKSPACE" => workspace,
             "PATH" => "#{bin}:#{ENV.fetch('PATH')}"}
      [1, 0].each do |result|
        %w[python3 security].each do |command|
          File.write(File.join(bin, command), "#!/bin/sh\nexit #{result}\n")
          File.chmod(0o700, File.join(bin, command))
        end
        _stdout, stderr, status = Open3.capture3(env, "bash", script)
        if result == 1
          refute status.success?
          assert File.exist?(manifest)
          assert File.exist?(File.join(staging, "release.keychain-db"))
          assert_includes stderr, "deleting the temporary keychain"
          assert_includes stderr, "retained cleanup state for retry"
          refute File.exist?(build)
        else
          assert status.success?, stderr
          refute File.exist?(staging)
        end
      end
    end
  end

  def test_cancellation_cleanup_removes_all_owned_profiles_and_reports_invalid_manifests
    script = File.expand_path("../../scripts/ios/cleanup-release.sh", __dir__)
    program = <<~'PY'
      import contextlib, io, json, pathlib, subprocess, sys, tempfile
      from unittest.mock import patch
      script = pathlib.Path(sys.argv[1]).read_text()
      cleanup = script.split("<<'PY' || cleanup_status=1\n", 1)[1].split("\nPY\n", 1)[0]
      with tempfile.TemporaryDirectory() as temporary:
          root = pathlib.Path(temporary)
          signing = root / "signing"
          signing.mkdir()
          files = []
          for suffix in ("Library/Developer/Xcode/UserData/Provisioning Profiles", "Library/MobileDevice/Provisioning Profiles"):
              folder = root / suffix
              folder.mkdir(parents=True)
              for index in range(1, 4):
                  path = folder / (f"00000000-0000-0000-0000-00000000000{index}.mobileprovision")
                  path.write_text("fixture")
                  files.append(path)
          unrelated = root / "unrelated.mobileprovision"
          unrelated.write_text("keep")
          (signing / "old-keychains.json").write_text(json.dumps(["/fixture/login.keychain-db"]))
          for contents, fails in ((json.dumps([str(path) for path in files]), False), (json.dumps([str(unrelated)]), True), ("incomplete", True)):
              (signing / "installed-profiles.json").write_text(contents)
              with patch.object(pathlib.Path, "home", return_value=root), patch.object(subprocess, "run") as run, patch.object(sys, "argv", ["cleanup", str(signing)]), contextlib.redirect_stderr(io.StringIO()):
                  try:
                      exec(compile(cleanup, "cleanup-release.sh", "exec"), {})
                      assert not fails
                  except SystemExit as result:
                      assert fails and result.code == 1
                  assert run.call_args.args[0] == ["security", "list-keychains", "-d", "user", "-s", "/fixture/login.keychain-db"]
          assert all(not path.exists() for path in files)
          assert unrelated.read_text() == "keep"
    PY
    output, status = Open3.capture2e("python3", "-", script, stdin_data: program)
    assert status.success?, output
  end

  private

  def with_signing
    Dir.mktmpdir do |dir|
      signing = FWBRelease::Signing.new(File.join(dir, "signing"), {})
      begin
        yield signing
      ensure
        signing.cleanup
      end
    end
  end

  def profile_for(spec)
    entitlements = {
      "application-identifier" => "#{FWBRelease::TEAM_ID}.#{spec.fetch(:app_id)}",
      "get-task-allow" => false
    }
    entitlements["com.apple.developer.healthkit"] = true if spec.fetch(:healthkit)
    entitlements["com.apple.security.application-groups"] = [FWBRelease::APP_GROUP] if spec.fetch(:app_group)
    entitlements["aps-environment"] = "production" if spec.fetch(:push)
    {
      "UUID" => "00000000-0000-0000-0000-00000000000#{FWBRelease::PROFILES.index(spec) + 1}",
      "DeveloperCertificates" => ["shared-certificate"], "TeamIdentifier" => [FWBRelease::TEAM_ID],
      "ExpirationDate" => Time.now + 3600, "Entitlements" => entitlements
    }
  end

  def with_prepared_fixture
    Dir.mktmpdir do |directory|
      commands = []
      failing_cleanup = []
      env = {
        "ASC_PRIVATE_KEY_P8_BASE64" => Base64.strict_encode64(OpenSSL::PKey::EC.generate("prime256v1").to_pem),
        "IOS_DISTRIBUTION_P12_BASE64" => Base64.strict_encode64("fixture-distribution-identity"),
        "IOS_DISTRIBUTION_P12_PASSWORD" => "fixture-password"
      }
      FWBRelease::PROFILES.each { |spec| env[spec.fetch(:secret)] = Base64.strict_encode64(Plist::Emit.dump(profile_for(spec))) }
      signing = FWBRelease::Signing.new(File.join(directory, "signing"), env)
      command = lambda do |*args|
        commands << args
        case args[1]
        when "cms" then File.read(args.last)
        when "list-keychains" then "\"/fixture/login.keychain-db\"\n"
        when "create-keychain" then File.write(args.last, "fixture-keychain"); ""
        when "find-identity"
          hash = OpenSSL::Digest::SHA1.hexdigest("shared-certificate").upcase
          "1) #{hash} \"Apple Distribution: FWB (#{FWBRelease::TEAM_ID})\"\n"
        else ""
        end
      end
      cleanup_command = lambda do |*args|
        commands << args
        success = !failing_cleanup.include?(args[1])
        FileUtils.rm_f(args.last) if success && args[1] == "delete-keychain"
        ["", "fixture-sensitive-error", Struct.new(:success?).new(success)]
      end
      Dir.stub(:home, directory) do
        FWBRelease.stub(:command!, command) do
          Open3.stub(:capture3, cleanup_command) do
            begin
              yield signing, directory, commands, failing_cleanup
            ensure
              failing_cleanup.clear
              signing.cleanup
            end
          end
        end
      end
    end
  end
end
