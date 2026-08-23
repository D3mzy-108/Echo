Pod::Spec.new do |s|
  s.name             = 'echo_neural_tts'
  s.version          = '0.1.0'
  s.summary          = 'On-device neural TTS: voice store plus sherpa-onnx engine.'
  s.description      = <<-DESC
A downloadable neural voice store (catalogue, download, native tar.bz2
extraction, verification) and a sherpa-onnx synthesis engine whose playback
completes only once the audio has genuinely finished.
                       DESC
  s.homepage         = 'https://github.com/demilade/echo_neural_tts'
  s.license          = { :type => 'Proprietary' }
  s.author           = { 'Demilade Ayinde' => 'demil.ayinde@gmail.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.public_header_files = 'Classes/**/*.h'
  s.dependency 'Flutter'
  s.platform         = :ios, '13.0'

  # Archive extraction. bzip2 ships with the SDK; nothing is vendored.
  s.libraries        = 'bz2'

  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
