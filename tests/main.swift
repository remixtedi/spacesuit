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

let tests: [(String, () -> Void)] = [
    ("test_wallhaven_size_cap_stops_oversized_downloads", test_wallhaven_size_cap_stops_oversized_downloads), // first: sets the session stub
    // Visor
    ("test_applying_sets_one_image_everywhere", test_applying_sets_one_image_everywhere),
    ("test_applying_converts_linked_store", test_applying_converts_linked_store),
    ("test_pick_avoids_current", test_pick_avoids_current),
    ("test_images_filters_extensions", test_images_filters_extensions),
    ("test_looks_like_image_reads_file_header", test_looks_like_image_reads_file_header),
    ("test_approvals_follow_file_contents", test_approvals_follow_file_contents),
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
    ("test_rotation_sets_the_picture_in_the_test_store", test_rotation_sets_the_picture_in_the_test_store),
    ("test_wallhaven_search_url_is_guest_sfw", test_wallhaven_search_url_is_guest_sfw),
    ("test_wallhaven_decodes_search_page", test_wallhaven_decodes_search_page),
    ("test_wallhaven_destination_rejects_untrusted", test_wallhaven_destination_rejects_untrusted),
    ("test_wallhaven_off_by_default_makes_no_requests", test_wallhaven_off_by_default_makes_no_requests),
    ("test_wallhaven_discard_preview_deletes_its_files", test_wallhaven_discard_preview_deletes_its_files),
    ("test_wallhaven_session_keeps_no_identifiers", test_wallhaven_session_keeps_no_identifiers),
    ("test_wallhaven_refuses_redirects_off_wallhaven", test_wallhaven_refuses_redirects_off_wallhaven),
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
]

// `scripts/build.sh --test <text>` runs only the tests whose name contains <text>.
let filter = CommandLine.arguments.dropFirst().first
for (name, run) in tests where filter.map(name.contains) ?? true {
    let before = failures
    run()
    print(failures == before ? "ok   \(name)" : "FAIL \(name)")
}
print(failures == 0 ? "all tests passed" : "\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
