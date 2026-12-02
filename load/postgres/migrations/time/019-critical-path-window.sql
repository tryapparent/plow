ALTER TABLE plow_load.critical_path_summary
    DROP CONSTRAINT critical_path_summary_check,
    ADD CHECK (cutoff_ms - window_start_ms IN (86400000, 604800000));
