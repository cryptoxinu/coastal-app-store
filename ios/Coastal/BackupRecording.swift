import Foundation

extension Ride {
    init(importing item: RiderArchive.Recording) throws {
        let summary = item.summary
        guard item.end >= item.start, item.ticks >= item.startTicks, item.setup.valid,
              (item.setupName?.count ?? 0) <= 32, (1...2).contains(item.pack ?? 1), (1...2).contains(item.inferredPack ?? 1),
              (1...5).contains(summary.modeSlot ?? 1), (0...50).contains(summary.peakMPH),
              (0...100).contains(summary.batteryStart), (0...100).contains(summary.batteryEnd),
              Ride.temperatures.contains(summary.celsius ?? 0), (0...1_000_000).contains(summary.gpsMiles ?? 0),
              summary.calibration == item.setup.calibration, summary.wheelMM == item.setup.diameter,
              summary.pulleyTeeth == item.setup.teeth, summary.miles >= 0, summary.durationSeconds >= 0,
              abs(summary.durationSeconds - item.end.timeIntervalSince(item.start)) <= 1.01
        else { throw BackupImport.Problem.invalid }
        if let check = item.gpsCheck {
            guard (0...10).contains(check.ratio), (0...1_000_000).contains(check.samples),
                  (0...1_000_000).contains(check.miles), (0...10).contains(check.spread),
                  (0...10).contains(check.distanceRatio ?? 1), (0.6...1.5).contains(check.calibration)
            else { throw BackupImport.Problem.invalid }
        }
        if let segments = item.segments {
            guard !segments.isEmpty, segments.count <= RideLog.maximumSamples else { throw BackupImport.Problem.invalid }
            var previous = item.startTicks
            for segment in segments {
                guard (0...4).contains(segment.mode), (previous...item.ticks).contains(segment.ticks),
                      (0...100).contains(segment.battery) else { throw BackupImport.Problem.invalid }
                previous = segment.ticks
            }
        }
        id = item.id
        source = item.board.map { "profile:" + $0.uuidString } ?? "unknown"
        start = item.start
        end = item.end
        setup = item.setup
        setupName = item.setupName
        mode = summary.modeSlot.map { $0 - 1 }
        startTicks = item.startTicks
        ticks = item.ticks
        initial = summary.batteryStart
        remaining = summary.batteryEnd
        peak = summary.peakMPH
        interrupted = summary.interrupted
        clean = item.clean
        gpsMiles = summary.gpsMiles
        gpsReliable = summary.gpsReliable
        gpsCheck = item.gpsCheck
        pack = item.pack
        inferredPack = item.inferredPack
        tripID = item.trip
        segments = item.segments
        celsius = summary.celsius
        guard validSnapshot else { throw BackupImport.Problem.invalid }
    }
}

extension RoutePoint {
    init(importing point: RiderArchive.Point) throws {
        guard (-90...90).contains(point.latitude), (-180...180).contains(point.longitude),
              (0...100).contains(point.horizontalAccuracy), (-12000...12000).contains(point.altitudeMeters ?? 0),
              (0...1000).contains(point.verticalAccuracy ?? 0), (0...100).contains(point.gpsMetersPerSecond ?? 0),
              (-150...150).contains(point.boardMPH ?? 0), (0...100).contains(point.battery ?? 0),
              (0...4).contains(point.mode ?? 0), (Int(Int32.min)...Int(Int32.max)).contains(point.power ?? 0)
        else { throw BackupImport.Problem.invalid }
        self.init(time: point.time, latitude: point.latitude, longitude: point.longitude,
                  altitude: point.altitudeMeters, verticalAccuracy: point.verticalAccuracy,
                  horizontalAccuracy: point.horizontalAccuracy, gpsSpeed: point.gpsMetersPerSecond,
                  battery: point.battery, boardMPH: point.boardMPH, power: point.power, mode: point.mode)
    }
}

extension RideLog {
    var validForImport: Bool {
        guard version == Self.currentVersion, board.count <= Self.maximumSamples, gps.count <= Self.maximumSamples else { return false }
        for sample in board {
            guard (0...4).contains(sample.mode ?? 0), (0...100).contains(sample.battery ?? 0),
                  (-150...150).contains(sample.stockMPH ?? 0), (Int(Int32.min)...Int(Int32.max)).contains(sample.power ?? 0) else { return false }
        }
        return gps.allSatisfy { sample in
            (0...100).contains(sample.speed) && (0...1000).contains(sample.speedAccuracy)
                && (0...1000).contains(sample.horizontalAccuracy) && (0...360).contains(sample.course ?? 0)
                && (0...360).contains(sample.courseAccuracy ?? 0)
        }
    }
}
