//
//  LogStore.swift
//  ADFinder
//
//  Created by Mario Esposito on 6/13/25.
//

import Foundation
import Observation

struct LogEntry: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let text: String

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    var formattedTimestamp: String {
        return LogEntry.formatter.string(from: timestamp)
    }

    init(text: String) {
        self.timestamp = Date()
        self.text = text
    }
}

@Observable
@MainActor
class LogStore {
    static let shared = LogStore()
    static let maxMessages = 2_000

    private(set) var messages: [LogEntry] = []

    var fullLogAsText: String {
        messages.map { "\($0.formattedTimestamp) \($0.text)" }.joined(separator: "\n")
    }

    private init() {}

    func add(message: String) {
        let cleanedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedMessage.isEmpty else { return }
        messages.append(LogEntry(text: cleanedMessage))
        if messages.count > Self.maxMessages {
            messages.removeFirst(messages.count - Self.maxMessages)
        }
    }

    func clear() {
        messages.removeAll()
    }
}
