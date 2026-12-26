import Foundation

// Test runner: plain asserts, no framework. Built by `scripts/build.sh --test`
// together with Sources/Tools (the UI-free tool logic).

var failures = 0

func check(_ condition: Bool, _ message: String, file: String = #fileID, line: Int = #line) {
    if !condition {
        failures += 1
        print("FAIL \(file):\(line): \(message)")
    }
}

// Every run starts from empty settings, so no test depends on what an earlier run left behind.
// The test binary has its own defaults domain, never the app's.
UserDefaults.standard.removePersistentDomain(forName: ProcessInfo.processInfo.processName)

let tests: [(String, @MainActor () -> Void)] = [
    ("test_wallhaven_size_cap_stops_oversized_downloads", test_wallhaven_size_cap_stops_oversized_downloads), // first: sets the session stub
    ("test_wallhaven_requests_fail_or_stop_once", test_wallhaven_requests_fail_or_stop_once), // uses that stub
    // Visor
    ("test_applying_sets_one_image_everywhere", test_applying_sets_one_image_everywhere),
    ("test_applying_converts_linked_store", test_applying_converts_linked_store),
    ("test_pick_avoids_current", test_pick_avoids_current),
    ("test_images_filters_extensions", test_images_filters_extensions),
    ("test_looks_like_image_reads_file_header", test_looks_like_image_reads_file_header),
    ("test_approvals_follow_file_contents", test_approvals_follow_file_contents),
    ("test_saved_hashes_only_shorten_the_waiting_list", test_saved_hashes_only_shorten_the_waiting_list),
    ("test_visor_corrects_and_deletes_saved_hashes", test_visor_corrects_and_deletes_saved_hashes),
    ("test_copy_into_folder_never_overwrites", test_copy_into_folder_never_overwrites),
    ("test_approved_only_holds_back_new_pictures", test_approved_only_holds_back_new_pictures),
    ("test_next_in_order_wraps", test_next_in_order_wraps),
    ("test_current_image_reads_back", test_current_image_reads_back),
    ("test_set_backs_up_once_and_restore_puts_it_back", test_set_backs_up_once_and_restore_puts_it_back),
    ("test_empty_folder_keeps_rotating", test_empty_folder_keeps_rotating),
    ("test_resume_keeps_saved_countdown", test_resume_keeps_saved_countdown),
    ("test_resume_changes_when_overdue", test_resume_changes_when_overdue),
    ("test_rotation_off_clears_countdown", test_rotation_off_clears_countdown),
    ("test_rotation_is_off_until_turned_on", test_rotation_is_off_until_turned_on),
    ("test_next_does_not_wait_for_a_running_folder_scan", test_next_does_not_wait_for_a_running_folder_scan),
    ("test_rotation_sets_the_picture_in_the_test_store", test_rotation_sets_the_picture_in_the_test_store),
    ("test_next_uses_only_approved_pictures_with_unchanged_contents", test_next_uses_only_approved_pictures_with_unchanged_contents),
    ("test_wallhaven_search_url_is_guest_sfw", test_wallhaven_search_url_is_guest_sfw),
    ("test_wallhaven_decodes_search_page", test_wallhaven_decodes_search_page),
    ("test_wallhaven_destination_rejects_untrusted", test_wallhaven_destination_rejects_untrusted),
    ("test_wallhaven_off_by_default_makes_no_requests", test_wallhaven_off_by_default_makes_no_requests),
    ("test_wallhaven_discard_preview_deletes_its_files", test_wallhaven_discard_preview_deletes_its_files),
    ("test_wallhaven_session_keeps_no_identifiers", test_wallhaven_session_keeps_no_identifiers),
    ("test_wallhaven_refuses_redirects_off_wallhaven", test_wallhaven_refuses_redirects_off_wallhaven),
    // Updates
    ("test_update_offers_only_a_newer_release", test_update_offers_only_a_newer_release),
    ("test_update_shows_why_the_installer_stopped", test_update_shows_why_the_installer_stopped),
    ("test_update_is_off_in_a_build_without_the_installer", test_update_is_off_in_a_build_without_the_installer),
    ("test_update_notifies_once_per_version_and_asks_only_later", test_update_notifies_once_per_version_and_asks_only_later),
    ("test_update_check_by_hand_always_answers", test_update_check_by_hand_always_answers),
    ("test_release_notes_parse_the_changelog", test_release_notes_parse_the_changelog),
    ("test_release_notes_show_once_after_an_update", test_release_notes_show_once_after_an_update),
    // MCP
    ("test_mcp_requests_check_argument_names_and_types", test_mcp_requests_check_argument_names_and_types),
    ("test_mcp_tools_map_to_commands", test_mcp_tools_map_to_commands),
    ("test_mcp_catalog_is_valid", test_mcp_catalog_is_valid),
    ("test_mcp_socket_exists_only_while_on_and_is_private", test_mcp_socket_exists_only_while_on_and_is_private),
    ("test_mcp_settings_tools_change_the_live_models", test_mcp_settings_tools_change_the_live_models),
    ("test_mcp_picture_tools_approve_add_and_refuse_unknown_names", test_mcp_picture_tools_approve_add_and_refuse_unknown_names),
    ("test_mcp_refuses_folders_and_changes_that_would_show_a_permission_prompt", test_mcp_refuses_folders_and_changes_that_would_show_a_permission_prompt),
    ("test_mcp_socket_answers_busy_and_drops_slow_clients", test_mcp_socket_answers_busy_and_drops_slow_clients),
    ("test_mcp_clients_build_quoted_commands", test_mcp_clients_build_quoted_commands),
    ("test_mcp_clients_parse_status", test_mcp_clients_parse_status),
    ("test_mcp_clients_add_remove_and_status_run_the_cli", test_mcp_clients_add_remove_and_status_run_the_cli),
    ("test_mcp_claude_config_file_only_proves_added", test_mcp_claude_config_file_only_proves_added),
    ("test_mcp_connections_check_off_the_main_thread", test_mcp_connections_check_off_the_main_thread),
    // Usage
    ("test_usage_signal_carries_only_the_random_id", test_usage_signal_carries_only_the_random_id),
    ("test_usage_day_is_the_utc_calendar_day", test_usage_day_is_the_utc_calendar_day),
    // Jetpack
    ("test_fixed1616", test_fixed1616),
    ("test_payload_layout", test_payload_layout),
    ("test_augment_header", test_augment_header),
    ("test_postedSign_naturalOff", test_postedSign_naturalOff),
    ("test_clamp_and_prediction", test_clamp_and_prediction),
    ("test_speed_map", test_speed_map),
    ("test_augmented_end_carries_speed", test_augmented_end_carries_speed),
    ("test_jump_plan", test_jump_plan),
    ("test_jump_plan_target_elsewhere_is_nil", test_jump_plan_target_elsewhere_is_nil),
    ("test_follow_target_offscreen_elsewhere_goes", test_follow_target_offscreen_elsewhere_goes),
    ("test_follow_target_onscreen_stays", test_follow_target_onscreen_stays),
    ("test_follow_target_all_desktops_stays", test_follow_target_all_desktops_stays),
    ("test_follow_target_minimized_here_stays", test_follow_target_minimized_here_stays),
    ("test_follow_target_no_normal_windows_uses_others", test_follow_target_no_normal_windows_uses_others),
    ("test_follow_gate_echo_and_suppression", test_follow_gate_echo_and_suppression),
    ("test_follow_gate_other_app_clears_echo", test_follow_gate_other_app_clears_echo),
    ("test_follow_gate_knows_its_own_space_change", test_follow_gate_knows_its_own_space_change),
    ("test_follow_minimized_elsewhere_stays_and_restores", test_follow_minimized_elsewhere_stays_and_restores),
    ("test_follow_minimized_plus_real_window_goes", test_follow_minimized_plus_real_window_goes),
    ("test_overview_window_marks_mission_control", test_overview_window_marks_mission_control),
    ("test_jump_speed_is_instant_for_several_steps", test_jump_speed_is_instant_for_several_steps),
    ("test_start_index_trusts_prediction_through_a_slide", test_start_index_trusts_prediction_through_a_slide),
    ("test_never_restores_shortcuts_it_did_not_turn_off", test_never_restores_shortcuts_it_did_not_turn_off),
    ("test_restores_shortcuts_it_turned_off_once", test_restores_shortcuts_it_turned_off_once),
    ("test_leaves_shortcuts_the_user_turned_off", test_leaves_shortcuts_the_user_turned_off),
    ("test_swipe_end_without_motion_stops_tracking", test_swipe_end_without_motion_stops_tracking),
    ("test_companion_tap_is_on_only_during_a_swipe", test_companion_tap_is_on_only_during_a_swipe),
    ("test_gestures_pass_while_the_swipe_tap_is_silently_off", test_gestures_pass_while_the_swipe_tap_is_silently_off),
    // Comms
    ("test_comms_four_cc_selectors_match_bt_audio_hal_plugin", test_comms_four_cc_selectors_match_bt_audio_hal_plugin),
    ("test_comms_discovery_carries_model_uid", test_comms_discovery_carries_model_uid),
    ("test_comms_explicit_stereo_channels_preferred_to_force_centered_balance", test_comms_explicit_stereo_channels_preferred_to_force_centered_balance),
    ("test_comms_stereo_balance_rollback_when_profile_flips_mid_write", test_comms_stereo_balance_rollback_when_profile_flips_mid_write),
    ("test_comms_stereo_balance_rollback_when_right_channel_write_fails", test_comms_stereo_balance_rollback_when_right_channel_write_fails),
    ("test_comms_rebalance_equalizes_drifted_left_and_right_channels", test_comms_rebalance_equalizes_drifted_left_and_right_channels),
    ("test_comms_entry_clamps_loud_asymmetric_bluetoothd_spike_then_fades_in_centered", test_comms_entry_clamps_loud_asymmetric_bluetoothd_spike_then_fades_in_centered),
    ("test_comms_idle_reenable_after_fade_out_restores_saved_volume_centered", test_comms_idle_reenable_after_fade_out_restores_saved_volume_centered),
    ("test_comms_idle_entry_restore_centers_lopsided_bluetoothd_push", test_comms_idle_entry_restore_centers_lopsided_bluetoothd_push),
    ("test_comms_idle_entry_stops_reasserting_after_manual_volume_change", test_comms_idle_entry_stops_reasserting_after_manual_volume_change),
    ("test_comms_hid_blocked_headset_is_not_reported_as_unsupported", test_comms_hid_blocked_headset_is_not_reported_as_unsupported),
    ("test_comms_shen_zero_does_not_block_when_allowed", test_comms_shen_zero_does_not_block_when_allowed),
    ("test_comms_air_pods_max2_flags_are_usable", test_comms_air_pods_max2_flags_are_usable),
    ("test_comms_air_pods_max_detection_uses_product_id_then_name", test_comms_air_pods_max_detection_uses_product_id_then_name),
    ("test_comms_headset_symbol_matches_model", test_comms_headset_symbol_matches_model),
    ("test_comms_missing_shal_falls_back_to_capability_flags", test_comms_missing_shal_falls_back_to_capability_flags),
    ("test_comms_unsupported_headset_is_neither_usable_nor_hid_blocked", test_comms_unsupported_headset_is_neither_usable_nor_hid_blocked),
    ("test_comms_discovery_order_puts_usable_then_hid_blocked_then_unsupported", test_comms_discovery_order_puts_usable_then_hid_blocked_then_unsupported),
    ("test_comms_blocked_state_badge", test_comms_blocked_state_badge),
    ("test_comms_picker_status_per_headset", test_comms_picker_status_per_headset),
    ("test_comms_below_high_stereo_states", test_comms_below_high_stereo_states),
    ("test_comms_notifies_when_worn_airpods_drop_during_a_call", test_comms_notifies_when_worn_airpods_drop_during_a_call),
    ("test_comms_no_notification_when_airpods_are_taken_off", test_comms_no_notification_when_airpods_are_taken_off),
    ("test_comms_no_notification_without_a_call_or_when_off", test_comms_no_notification_without_a_call_or_when_off),
    ("test_comms_refused_notification_permission_turns_the_option_off", test_comms_refused_notification_permission_turns_the_option_off),
    ("test_comms_audio_mode_label_names_profile_and_rate", test_comms_audio_mode_label_names_profile_and_rate),
    ("test_comms_keeps_connected_bluetooth_input_devices_deduped_in_order", test_comms_keeps_connected_bluetooth_input_devices_deduped_in_order),
    ("test_comms_ignores_non_bluetooth_non_input_and_unnamed_devices", test_comms_ignores_non_bluetooth_non_input_and_unnamed_devices),
    ("test_comms_blocked_by_hid_then_recovers_automatically_when_shal_returns", test_comms_blocked_by_hid_then_recovers_automatically_when_shal_returns),
    ("test_comms_keyboard_connecting_while_engaged_releases_then_reengages", test_comms_keyboard_connecting_while_engaged_releases_then_reengages),
    ("test_comms_shen_zero_with_shal_one_engages_normally", test_comms_shen_zero_with_shal_one_engages_normally),
    ("test_comms_blocked_while_off_still_shows_blocked_state", test_comms_blocked_while_off_still_shows_blocked_state),
    ("test_comms_hid_name_lookup_is_cached_across_listener_storms", test_comms_hid_name_lookup_is_cached_across_listener_storms),
    ("test_comms_engaging_while_audio_plays_falls_back_to_waiting_for_pause_when_busy_engage_lands_low", test_comms_engaging_while_audio_plays_falls_back_to_waiting_for_pause_when_busy_engage_lands_low),
    ("test_comms_engaging_while_audio_plays_engages48k_immediately_when_hardware_allows_it", test_comms_engaging_while_audio_plays_engages48k_immediately_when_hardware_allows_it),
    ("test_comms_air_pods_max2_falls_back_to_waiting_for_output_idle_then_engages48k", test_comms_air_pods_max2_falls_back_to_waiting_for_output_idle_then_engages48k),
    ("test_comms_busy_engage_race_starting_playback_before_hardware_queue_falls_back_to_waiting_for_pause", test_comms_busy_engage_race_starting_playback_before_hardware_queue_falls_back_to_waiting_for_pause),
    ("test_comms_busy_engage_failure_persists_across_manual_toggles", test_comms_busy_engage_failure_persists_across_manual_toggles),
    ("test_comms_successful_busy_engage_clears_busy_flag_so_later_low_stereo_does_not_disable_busy_engage", test_comms_successful_busy_engage_clears_busy_flag_so_later_low_stereo_does_not_disable_busy_engage),
    ("test_comms_discovery_burst_when_input_appears_late_starts_keeper_once_without_exhausting_retries", test_comms_discovery_burst_when_input_appears_late_starts_keeper_once_without_exhausting_retries),
    ("test_comms_late_input_device_updates_active_input_id_even_when_prewarm_mic_is_off", test_comms_late_input_device_updates_active_input_id_even_when_prewarm_mic_is_off),
    ("test_comms_engine_rechecks_output_io_on_hardware_queue_before_btfo", test_comms_engine_rechecks_output_io_on_hardware_queue_before_btfo),
    ("test_comms_rapid_off_on_completes_release_and_waits_for_a2_dp_before_reengaging", test_comms_rapid_off_on_completes_release_and_waits_for_a2_dp_before_reengaging),
    ("test_comms_disable_shows_disabling_until_release_finishes", test_comms_disable_shows_disabling_until_release_finishes),
    ("test_comms_input_keeper_starts_only_after_profile_reaches_sco", test_comms_input_keeper_starts_only_after_profile_reaches_sco),
    ("test_comms_instant_mic_starts_when_input_device_appears_after_engage", test_comms_instant_mic_starts_when_input_device_appears_after_engage),
    ("test_comms_does_not_stick_on_switching_while_another_device_owns_the_air_pods", test_comms_does_not_stick_on_switching_while_another_device_owns_the_air_pods),
    ("test_comms_waits_while_another_device_owns_the_air_pods_then_engages_when_they_come_back", test_comms_waits_while_another_device_owns_the_air_pods_then_engages_when_they_come_back),
    ("test_comms_another_device_taking_over_releases_then_reengages_when_the_air_pods_come_back", test_comms_another_device_taking_over_releases_then_reengages_when_the_air_pods_come_back),
    ("test_comms_losing_the_route_mid_engage_does_not_stick_on_switching", test_comms_losing_the_route_mid_engage_does_not_stick_on_switching),
    ("test_comms_engine_sends_nothing_while_another_device_owns_the_air_pods", test_comms_engine_sends_nothing_while_another_device_owns_the_air_pods),
    ("test_comms_landing_in_low_stereo_recovers_once_when_output_is_idle", test_comms_landing_in_low_stereo_recovers_once_when_output_is_idle),
    ("test_comms_low_stereo_recovery_runs_at_most_once_per_enable", test_comms_low_stereo_recovery_runs_at_most_once_per_enable),
    ("test_comms_listener_storm_coalesces_into_few_scans_off_main_thread", test_comms_listener_storm_coalesces_into_few_scans_off_main_thread),
    ("test_comms_shutdown_releases_synchronously", test_comms_shutdown_releases_synchronously),
    ("test_comms_case_reconnect_adopts_already_active_high_stereo_sco", test_comms_case_reconnect_adopts_already_active_high_stereo_sco),
    ("test_comms_orphaned_idle_low_sco_clears_btfo_and_recovers_high_stereo", test_comms_orphaned_idle_low_sco_clears_btfo_and_recovers_high_stereo),
    ("test_comms_external_mic_in_low_sco_waits_for_a2_dp", test_comms_external_mic_in_low_sco_waits_for_a2_dp),
    ("test_comms_external_mic_ending_with_idle_low_sco_cycles_btfo_to_break_hang_timer", test_comms_external_mic_ending_with_idle_low_sco_cycles_btfo_to_break_hang_timer),
    ("test_comms_external_mic_ending_with_latched_sco_retries_and_recovers", test_comms_external_mic_ending_with_latched_sco_retries_and_recovers),
    ("test_comms_selecting_a_headset_owned_elsewhere_releases_the_engaged_one", test_comms_selecting_a_headset_owned_elsewhere_releases_the_engaged_one),
    ("test_comms_unreadable_profile_while_waiting_keeps_waiting", test_comms_unreadable_profile_while_waiting_keeps_waiting),
    ("test_comms_engine_rereads_the_route_after_the_idle_sco_settle", test_comms_engine_rereads_the_route_after_the_idle_sco_settle),
    ("test_comms_battery_saver_starts_a_fresh_idle_window_when_the_air_pods_come_back", test_comms_battery_saver_starts_a_fresh_idle_window_when_the_air_pods_come_back),
    ("test_comms_waiting_for_the_route_stops_polling_while_blocked_and_re_arms_afterwards", test_comms_waiting_for_the_route_stops_polling_while_blocked_and_re_arms_afterwards),
    ("test_comms_takeover_and_return_when_btfo_written_during_hnet_is_not_latched", test_comms_takeover_and_return_when_btfo_written_during_hnet_is_not_latched),
    ("test_comms_fake_drops_a_superseded_reconfigure", test_comms_fake_drops_a_superseded_reconfigure),
    ("test_comms_mid_engage_takeover_survives_unreadable_profile_and_silent_return", test_comms_mid_engage_takeover_survives_unreadable_profile_and_silent_return),
    ("test_comms_engine_detects_takeover_during_sco_start_without_listener_notification", test_comms_engine_detects_takeover_during_sco_start_without_listener_notification),
    ("test_comms_hid_recovery_keeps_waiting_until_profile_is_readable", test_comms_hid_recovery_keeps_waiting_until_profile_is_readable),
    ("test_comms_returning_high_stereo_session_can_be_adopted_after_busy_engage_failure", test_comms_returning_high_stereo_session_can_be_adopted_after_busy_engage_failure),
    ("test_comms_input_appearing_on_takeover_drains_before_release", test_comms_input_appearing_on_takeover_drains_before_release),
    ("test_comms_takeover_supersedes_deferred_battery_saver_release", test_comms_takeover_supersedes_deferred_battery_saver_release),
    ("test_comms_engine_rechecks_ownership_after_volume_preparation", test_comms_engine_rechecks_ownership_after_volume_preparation),
    ("test_comms_low_sco_return_retries_interrupted_release_before_new_engage", test_comms_low_sco_return_retries_interrupted_release_before_new_engage),
    ("test_comms_release_remembers_takeover_when_profile_is_unreadable_during_input_drain", test_comms_release_remembers_takeover_when_profile_is_unreadable_during_input_drain),
    ("test_comms_presets_apply_and_custom_detection_works", test_comms_presets_apply_and_custom_detection_works),
    ("test_comms_no_mic_prompt_while_setup_guide_is_open", test_comms_no_mic_prompt_while_setup_guide_is_open),
    ("test_comms_setup_guide_opens_on_first_enable_only", test_comms_setup_guide_opens_on_first_enable_only),
    ("test_comms_balanced_defers_while_playing_up_to30_minute_hard_cap", test_comms_balanced_defers_while_playing_up_to30_minute_hard_cap),
    ("test_comms_battery_saver_waits_for_audio_pause_then_releases_and_wakes_on_mic_activity", test_comms_battery_saver_waits_for_audio_pause_then_releases_and_wakes_on_mic_activity),
    ("test_comms_mouse_ends_an_idle_pause_at_once_but_not_battery_savers", test_comms_mouse_ends_an_idle_pause_at_once_but_not_battery_savers),
    ("test_comms_battery_saver_resets_mic_idle_window_on_headset_reconnect", test_comms_battery_saver_resets_mic_idle_window_on_headset_reconnect),
    ("test_comms_battery_saver_resets_mic_idle_window_on_system_wake", test_comms_battery_saver_resets_mic_idle_window_on_system_wake),
    ("test_comms_log_redacts_user_text_only_when_persisted", test_comms_log_redacts_user_text_only_when_persisted),
    ("test_comms_log_keeps_public_text_numbers_and_booleans", test_comms_log_keeps_public_text_numbers_and_booleans),
    ("test_comms_log_concatenation_keeps_both_renderings", test_comms_log_concatenation_keeps_both_renderings),
    ("test_comms_log_persists_only_the_redacted_text", test_comms_log_persists_only_the_redacted_text),
    ("test_comms_log_memory_keeps_verbatim_text", test_comms_log_memory_keeps_verbatim_text),
    ("test_comms_log_clear_leaves_only_redacted_persisted_text", test_comms_log_clear_leaves_only_redacted_persisted_text),
]

// `scripts/build.sh --test <text>` runs only the tests whose name contains <text>.
let filter = CommandLine.arguments.dropFirst().first
// build.sh splits the run over processes with SPACESUIT_TEST_SHARD=<index>/<count>. The tests that
// wait the longest and pass on their own are dealt out over shards 1 and up; the rest share settings and the
// Wallhaven session, so they stay together, in order, in shard 0.
let shard = ProcessInfo.processInfo.environment["SPACESUIT_TEST_SHARD"]?.split(separator: "/").compactMap { Int($0) }
func inShard(_ index: Int, _ name: String) -> Bool {
    guard let shard else { return true }
    let dealtOut = ["test_comms_", "test_mcp_clients_", "test_mcp_socket_"].contains(where: name.hasPrefix)
    return (dealtOut ? 1 + index % (shard[1] - 1) : 0) == shard[0]
}
for (index, (name, run)) in tests.enumerated() where inShard(index, name) && filter.map(name.contains) ?? true {
    let before = failures
    MainActor.assumeIsolated { run() }  // the runner is on the main thread; Comms tests need the main actor
    print(failures == before ? "ok   \(name)" : "FAIL \(name)")
}
// One shard is not the whole run: build.sh says "all tests passed" once every shard has.
if failures > 0 { print("\(failures) check(s) failed") } else if shard == nil { print("all tests passed") }
exit(failures == 0 ? 0 : 1)
