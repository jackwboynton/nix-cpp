#include <zlib.h>
#include <answer.h>

import std;

int main() {
  if (emscripten_answer() != 42) return 4;
  const std::string original = "Nix static dependency round trip";
  std::vector<unsigned char> compressed(compressBound(original.size()));
  auto compressed_size = static_cast<uLongf>(compressed.size());
  if (compress(compressed.data(), &compressed_size,
               reinterpret_cast<const Bytef*>(original.data()), original.size()) != Z_OK)
    return 1;
  std::vector<unsigned char> decoded(original.size());
  auto decoded_size = static_cast<uLongf>(decoded.size());
  if (uncompress(decoded.data(), &decoded_size, compressed.data(), compressed_size) != Z_OK)
    return 2;
  if (std::string(decoded.begin(), decoded.end()) != original) return 3;
  std::cout << "Emscripten: import std + static zlib round trip passed\n";
}
