//
//  Video.swift
//  VideosContent
//
//  Created by Manoel Lins on 11/10/22.
//

import Foundation
import AVFoundation
//import Eval


class Video: NSObject {
    var name: String
        var length: Double
        var resolution: CGSize!
        var format: String
        var path: String
        var size: Double
        var fps: String
        var bitrate:Float
        
        
        init(name: String, length: Double, resolution: CGSize,format: String, path: String) {
            self.name = name
            self.length = length
            self.resolution = resolution
            self.format = format
            self.path = path
            self.size = 0
            self.fps = "0.0"
            self.bitrate = 0.0
            
        }
        
        
        init(url: URL){
            self.name = url.lastPathComponent
            self.length = AVURLAsset(url: url).duration.seconds
            self.format = "mp4"
            let path = url.path
            self.path = path.replacingOccurrences(of: url.lastPathComponent, with: "")
            
            do {
                let resources = try url.resourceValues(forKeys:[.fileSizeKey])
                let fileSize = resources.fileSize!
                self.size = Double(fileSize)/1000000
                self.resolution = CGSize(width: 0,height: 0)
            } catch {
                self.size = 0
                print("Error: \(error)")
            }
            
            let asset = AVURLAsset(url: url)
            let assetTrack = asset.tracks(withMediaType: .video)
            
            self.fps = String(assetTrack.first?.nominalFrameRate ?? 0.0)
            self.bitrate = assetTrack.first?.estimatedDataRate ?? 0.0
        }
    
        init(url: URL,details:[String]){
            
            self.name = url.lastPathComponent
           
            self.format = "mp4"
            let path = url.path
            self.path = path.replacingOccurrences(of: url.lastPathComponent, with: "")
            
            do {
                let resources = try url.resourceValues(forKeys:[.fileSizeKey])
                let fileSize = resources.fileSize ?? 0
                    self.size = Double(fileSize)/1000000
                } catch {
                  self.size = 0
                  print("Error: \(error)")
            }
            
            if (details.count < 5) {
                self.length = 0.0
                self.resolution = CGSize(width: 0, height: 0)
                self.fps = "0.0"
                self.bitrate = 0.0
            }else {
                self.length = Double(details[3]) ?? 0
                self.resolution = CGSize(width: Double(details[0]) ?? 0, height: Double(details[1]) ?? 0)

                self.fps = evalFps(string: details[2])
                self.bitrate = Float(details[4].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0.0
            }
            
        }
    
    }
