//
//  MockFeedbackWidget.swift
//  Countly
//
//  Created by Arif Burak Demiray on 4.04.2025.
//  Copyright © 2025 Countly. All rights reserved.
//


import Countly

// CountlyFeedbackWidget only exposes its API on iOS and visionOS.
#if os(iOS) || os(visionOS)
class MockFeedbackWidget: CountlyFeedbackWidget {
    private let _id: String
    private let _type: CLYFeedbackWidgetType
    private let _name: String
    private let _tags: [String]

    override var id: String { return _id }
    override var type: CLYFeedbackWidgetType { return _type }
    override var name: String { return _name }
    override var tags: [String] { return _tags }

    init(
        id: String,
        type: CLYFeedbackWidgetType,
        name: String = "",
        tags: [String] = []
    ) {
        self._id = id
        self._type = type
        self._name = name
        self._tags = tags
        super.init()
    }
}
#endif
