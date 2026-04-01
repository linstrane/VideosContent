//
//  ViewController.swift
//  VideosContent
//
//  Created by Manoel Lins on 11/10/22.
//

import Cocoa
import AVFoundation
import AVKit




class ViewController: NSViewController {
    var videoFiles = [Video]()
    var initFiles = [Video]()
    var playerAV: AVPlayer!
    var currentPath = ""
    
    override func viewDidLoad() {
        super.viewDidLoad()
        VideosTableView.doubleAction = #selector(handleDoubleClick)

        // Do any additional setup after loading the view.
    }

    override var representedObject: Any? {
        didSet {
        // Update the view, if already loaded.
        }
    }

    @IBOutlet weak var VideoPlayerView: AVPlayerView!
    
    @IBAction func choseFolderButton(_ sender: NSButton) {
        let videoFolderDialog: NSOpenPanel = NSOpenPanel()
        
        videoFolderDialog.prompt = "Open"
        videoFolderDialog.canChooseDirectories = true
        videoFolderDialog.canChooseFiles = false
        _ = videoFolderDialog.runModal()
        if videoFolderDialog.url?.path != nil {
            videoFiles.removeAll()
            currentPath = String(describing:videoFolderDialog.url!.path)
            findAllFiles(folder: currentPath)
        }

        self.VideosTableView.reloadData()
    }
    
    @IBOutlet weak var UseFFprobeCheckbox: NSButton!
    
    @IBOutlet weak var SameDurationCheckbox: NSButton!
    
    @IBAction func SameDuration(_ sender: NSButton) {
        if( SameDurationCheckbox.state == NSControl.StateValue.on ) {
            videoFiles = findSameDurationVideos(videos: videoFiles, time: 0.5)
        } else {
            videoFiles = initFiles
        }
        self.VideosTableView.reloadData()
    }
    
    @IBAction func RefreshVideos(_ sender: Any) {
        if(currentPath != "") {
            videoFiles.removeAll()
            findAllFiles(folder: currentPath)
            self.VideosTableView.reloadData()
        } 
        
    }
    
    @IBOutlet weak var VideosTableView: NSTableView!
    
    @IBOutlet weak var DeleteButton: NSButton!
    
    @IBAction func DeleteVideo(_ sender: NSButtonCell) {
        print(DeleteButton.tag)
    }
   
    
    func playvideo(videourl: String) {
       
        let videoURL = URL(fileURLWithPath: videourl)
            playerAV = AVPlayer(url: videoURL)
        let playerURL = AVPlayer(url: URL(fileURLWithPath: videourl))
        VideoPlayerView.player = playerURL
        VideoPlayerView.player?.play()
        
    }
    
    @objc func handleDoubleClick() {
        let clickedRow = VideosTableView.clickedRow
        let video = videoFiles[clickedRow].name
        let folder = videoFiles[clickedRow].path
        let videourl = folder+video
        playvideo(videourl: videourl)
    }
    
    func callffprobe(_ file:String) throws -> String {

        let task:Process = Process()
        let pipe:Pipe = Pipe()

        task.launchPath = "/bin/bash"
        task.arguments = ["-c", "/usr/local/bin/ffprobe -v error -select_streams v:0 -show_entries stream=duration,width,height,bit_rate,r_frame_rate -of csv=p=0:s=, "+"'"+file+"'"] //"'/Users/manoellins/Downloads/Hermes-e-Renato.avi'"]
        task.standardOutput = pipe
        task.launch()

        let handle = pipe.fileHandleForReading
        let data = handle.readDataToEndOfFile()
        guard let result_s = NSString(data: data, encoding: String.Encoding.utf8.rawValue) else { return "none" }
        print(result_s)
        return(String(result_s))
    }
    
    func findAllFiles(folder: String)
    {
        var videoFromFfprobeArray = [String]()
        let enumerator = FileManager.default.enumerator(atPath: folder)
        while let filename = enumerator?.nextObject() as? String {
            // Skip hidden files (starting with ".")
            if filename.hasPrefix(".") {
                continue
            }

            let fullPath = folder + "/" + filename
            let url = URL(fileURLWithPath: fullPath)

            // Skip directories
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: fullPath, isDirectory: &isDirectory), isDirectory.boolValue {
                continue
            }

            if UseFFprobeCheckbox.state == .on {
                do {
                    let videoFromFfprobe = try callffprobe(fullPath)
                    let videoFromFfprobeArray = videoFromFfprobe.components(separatedBy: ",")
                    let video = Video(url: url, details: videoFromFfprobeArray)
                    videoFiles.append(video)
                } catch {
                    print("Error: \(error)")
                }
            } else {
                let video = Video(url: url)
                video.resolution = resolutionForLocalVideo(url: url)
                videoFiles.append(video)
            }
        }
        initFiles = videoFiles

    }
    
    
    func sortVideos(videos: [Video], ascending: Bool, key: String)-> [Video]{
        var initial = videos
        var final:[Video] = []
        var cur = initial[0]
        var pos = 0
        var count = 0
        print(key)
        repeat {
            count = 0
            cur = initial[0]
            if ascending {
                for video in initial{
                    switch key {
                    case "name":
                        if (video.name <= cur.name) {
                            cur = video
                            pos = count
                        }
                    case "length":
                        if (video.length <= cur.length) {
                            cur = video
                            pos = count
                        }
                    case "size":
                        if (video.size <= cur.size) {
                            cur = video
                            pos = count
                        }
                    case "resolution":
                        if (video.resolution.width*video.resolution.height <= cur.resolution.width*cur.resolution.height) {
                            cur = video
                            pos = count
                        }
                    case "path":
                        if (video.length <= cur.length) {
                            cur = video
                            pos = count
                        }
                    case "fps":
                        if (video.fps <= cur.fps) {
                            cur = video
                            pos = count
                        }
                    case "bitrate":
                        if (video.bitrate <= cur.bitrate) {
                            cur = video
                            pos = count
                        }
                    default:
                        if (video.name <= cur.name) {
                            cur = video
                            pos = count
                        }
                    }
                count = count + 1
                }
            } else {
                for video in initial{
                    switch key {
                    case "name":
                        if (video.name >= cur.name) {
                            cur = video
                            pos = count
                        }
                    case "length":
                        if (video.length >= cur.length) {
                            cur = video
                            pos = count
                        }
                    case "size":
                        if (video.size >= cur.size) {
                            cur = video
                            pos = count
                        }
                    case "resolution":
                        if (video.resolution.width*video.resolution.height >= cur.resolution.width*cur.resolution.height) {
                            cur = video
                            pos = count
                        }
                    case "path":
                        if (video.path >= cur.path) {
                            cur = video
                            pos = count
                        }
                    case "fps":
                        if (video.fps >= cur.fps) {
                            cur = video
                            pos = count
                        }
                    case "bitrate":
                        if (video.bitrate >= cur.bitrate) {
                            cur = video
                            pos = count
                        }
                    default:
                        if (video.name >= cur.name) {
                            cur = video
                            pos = count
                        }
                    }
                count = count + 1
                }
            }
            final.append(cur)

            initial.remove(at: pos)
        } while initial.count != 0
        
        return(final)
    }
    



}

extension ViewController: NSTableViewDataSource, NSTableViewDelegate {
    

   func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
    
    guard let sortDescriptor = tableView.sortDescriptors.first else { return }
    
    videoFiles = sortVideos(videos: videoFiles, ascending: sortDescriptor.ascending, key: sortDescriptor.key ?? "name")

    VideosTableView.reloadData()
    }
    
  func numberOfRows(in tableView: NSTableView) -> Int {
      return (videoFiles.count)
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        
    guard let cell = tableView.makeView(withIdentifier: tableColumn!.identifier, owner: self) as? NSTableCellView else { return nil }
    
          if (tableColumn?.identifier)!.rawValue == "nameColumn" {
              cell.textField?.stringValue = videoFiles[row].name
          } else if (tableColumn?.identifier)!.rawValue == "pathColumn" {
              cell.textField?.stringValue = videoFiles[row].path
          } else if (tableColumn?.identifier)!.rawValue == "durationColumn" {
            cell.textField?.stringValue = timeString(time: videoFiles[row].length)
          } else if (tableColumn?.identifier)!.rawValue == "sizeColumn" {
            cell.textField?.stringValue = NSString(format: "%.1f", videoFiles[row].size) as String
                //String(videoFiles[row].size) Double(fileSize)/1000
          } else if (tableColumn?.identifier)!.rawValue == "fpsColumn"{
            cell.textField?.stringValue = videoFiles[row].fps
          } else if (tableColumn?.identifier)!.rawValue == "bitrateColumn"{
            cell.textField?.stringValue = NSString(format: "%.0f", videoFiles[row].bitrate/1000) as String
          } else {
            if (videoFiles[row].resolution != nil) {
                let width = videoFiles[row].resolution.width.description
                let height = videoFiles[row].resolution.height.description
                cell.textField?.stringValue = "\(width) x \(height)"
                }
          }
          //DeleteButton.tag = row
          return cell
    

  }
}
