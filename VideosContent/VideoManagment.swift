//
//  VideoManagment.swift
//  VideosContent
//
//  Created by Manoel Lins on 11/14/22.
//

import Foundation
import AVFoundation

func evalFps(string: String) -> String {
    let values = string.components(separatedBy: "/")
    if (values.count < 2) { return("0.0") }
    let numerator = values[0].trimmingCharacters(in: .whitespacesAndNewlines)
    let denomitor = values[1].trimmingCharacters(in: .whitespacesAndNewlines)

    let returnvalue = ((Double(numerator) ?? 0.0) / (Double(denomitor) ?? 0.0 ))
    return(NSString(format: "%.2f", returnvalue) as String)
}

func timeString(time: TimeInterval) -> String {
    let hour = Int(time) / 3600
    let minute = Int(time) / 60 % 60
    let second = Int(time) % 60

    // return formated string
    return String(format: "%02i:%02i:%02i", hour, minute, second)
}

func findSameDurationVideos(videos: [Video], time: Double)-> [Video] {
    let initial = videos
    var final:[Video] = []
    for ivideo in initial {
        for fvideo in initial{
            if (abs(ivideo.length - fvideo.length) <= time && !final.contains(fvideo) && (ivideo != fvideo)) {
                final.append(fvideo)
            }
        }
    }
    return(final)
}

func resolutionForLocalVideo(url:URL) -> CGSize?
{
    guard let track = AVURLAsset(url: url).tracks(withMediaType: AVMediaType.video).first else { return nil }
  let size = track.naturalSize.applying(track.preferredTransform)
    return CGSize(width: abs(size.width), height: abs(size.height))
}


