package com.lumosuite.qa.health;

import android.app.Activity;
import android.health.connect.HealthConnectException;
import android.health.connect.HealthConnectManager;
import android.health.connect.InsertRecordsResponse;
import android.health.connect.datatypes.*;
import android.health.connect.datatypes.Record;
import android.health.connect.datatypes.SleepSessionRecord.Stage;
import android.health.connect.datatypes.units.Mass;
import android.os.Bundle;
import android.os.OutcomeReceiver;
import android.widget.TextView;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.util.List;
import static android.health.connect.datatypes.SleepSessionRecord.StageType.*;

public final class Seed extends Activity {
    private static Metadata meta(String id) {
        return new Metadata.Builder().setClientRecordId(id).setClientRecordVersion(1)
            .setRecordingMethod(Metadata.RECORDING_METHOD_AUTOMATICALLY_RECORDED).build();
    }

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        TextView status = new TextView(this);
        setContentView(status);
        if (!android.os.Build.HARDWARE.startsWith("ranchu")
                || !"qa.seed".equals(getIntent().getAction())) {
            status.setText("Isolated emulator test only");
            return;
        }
        Instant start = LocalDate.now().minusDays(1).atStartOfDay(ZoneId.systemDefault()).toInstant();
        Instant before = start.minusSeconds(3600);
        List<Record> records = List.of(
            new StepsRecord.Builder(meta("steps"), start.plusSeconds(36000), start.plusSeconds(37800), 1850).build(),
            new WeightRecord.Builder(meta("morning"), start.plusSeconds(28800), Mass.fromGrams(66500)).build(),
            new WeightRecord.Builder(meta("evening"), start.plusSeconds(64800), Mass.fromGrams(67200)).build(),
            new ExerciseSessionRecord.Builder(meta("walk"), start.plusSeconds(36000), start.plusSeconds(37800),
                ExerciseSessionType.EXERCISE_SESSION_TYPE_WALKING).build(),
            new SleepSessionRecord.Builder(meta("staged"), before, start.plusSeconds(10800)).setStages(List.of(
                new Stage(before, start.plusSeconds(3600), STAGE_TYPE_SLEEPING_DEEP),
                new Stage(start.plusSeconds(3600), start.plusSeconds(4200), STAGE_TYPE_AWAKE),
                new Stage(start.plusSeconds(4200), start.plusSeconds(10800), STAGE_TYPE_SLEEPING_LIGHT)
            )).build(),
            new SleepSessionRecord.Builder(meta("unstaged"), start.plusSeconds(46800), start.plusSeconds(48600)).build()
        );
        getSystemService(HealthConnectManager.class).insertRecords(records, getMainExecutor(),
            new OutcomeReceiver<InsertRecordsResponse, HealthConnectException>() {
                public void onResult(InsertRecordsResponse result) {
                    status.setText("Inserted " + result.getRecords().size());
                }
                public void onError(HealthConnectException e) {
                    status.setText("Failed " + e.getErrorCode() + " " + e.getMessage());
                }
            });
    }
}
