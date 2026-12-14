//
//  MockAppearanceSettings.swift
//  Calendr
//
//  Created by Paker on 13/10/2024.
//

#if DEBUG

import RxSwift

class MockAppearanceSettings: AppearanceSettings {

    let appearanceMode: Observable<AppearanceMode>
    let workspaceAppearance: Observable<WorkspaceAppearance>
    let workspaceGlassBlur: Observable<Int>
    let workspaceGlassOpacity: Observable<Int>
    let popoverMaterial: Observable<PopoverMaterial>
    let textScaling: Observable<Double>
    let calendarTextScaling: Observable<Double>

    init(
        appearanceMode: Observable<AppearanceMode> = .just(.automatic),
        workspaceAppearance: Observable<WorkspaceAppearance> = .just(.glass),
        workspaceGlassBlur: Observable<Int> = .just(80),
        workspaceGlassOpacity: Observable<Int> = .just(35),
        popoverMaterial: Observable<PopoverMaterial> = .just(.popover),
        textScaling: Observable<Double> = .just(1),
        calendarTextScaling: Observable<Double> = .just(1)
    ) {
        self.appearanceMode = appearanceMode
        self.workspaceAppearance = workspaceAppearance
        self.workspaceGlassBlur = workspaceGlassBlur
        self.workspaceGlassOpacity = workspaceGlassOpacity
        self.popoverMaterial = popoverMaterial
        self.textScaling = textScaling
        self.calendarTextScaling = calendarTextScaling
    }
}

#endif
