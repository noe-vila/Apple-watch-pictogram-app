//
//  AddView.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 24/5/23.
//

import SwiftUI

struct AddView: View {
    @Environment(\.colorScheme) var colorScheme: ColorScheme
    @State private var taskName = ""
    @State private var selectedImage: Image? = Image(systemName: "figure.wave")
    @State private var selectedImageData: Data = Data()
    @State private var showingImageSearcher = false
    @State private var zeroTime = Calendar.current.startOfDay(for: .now)
    @State private var startTime = Calendar.current.startOfDay(for: .now)
    @State private var endTime = Calendar.current.startOfDay(for: .now)
    @State private var isStartTimeModified = false
    @State private var isFormValid = false
    @State private var showAddErrorAlert: Bool = false
    @State private var addErrorMessage: String = ""
    @State private var avgColor: UIColor = UIColor.white
    @State private var hasLoadedEditingTask = false
    var taskViewModel: TaskViewModel
    @StateObject var searchViewModel = SearchViewModel()
    @Binding var isPresentingAddView: Bool
    @Binding var refreshHome: Bool
    var initialPictogram: PictogramResult? = nil
    var editingTask: PictoTask? = nil
    
    
    var body: some View {
        VStack (spacing: 50) {
            if editingTask != nil {
                Text("EDITAR TAREA")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.secondary)
            }
            Spacer()
            taskNameField
            pictogramField
            startTimeField
            endTimeField
            Spacer()
            saveButton
        }
        .onChange(of: taskName, perform: { _ in
            validateForm()
        })
        .onChange(of: selectedImage, perform: { _ in
            validateForm()
        })
        .onChange(of: startTime, perform: { _ in
            if !isStartTimeModified {
                isStartTimeModified = true
                endTime = startTime // Set endDate to be the same as startDate
            }
            validateForm()
        })
        .onChange(of: endTime, perform: { _ in
            validateForm()
        })
        .padding()
        .onAppear {
            if let task = editingTask, !hasLoadedEditingTask {
                hasLoadedEditingTask = true
                prefill(from: task)
            } else if let initialPictogram, !hasSelectedPictogram {
                select(initialPictogram)
            }
        }
        .sheet(isPresented: $showingImageSearcher) {
            ImageSearcherView(selectedImage: $selectedImage, searchViewModel: searchViewModel) { pictogramResult in
                select(pictogramResult)
                showingImageSearcher = false
            }
        }

    }

    private func select(_ result: PictogramResult) {
        selectedImage = Image(uiImage: result.image)
        selectedImageData = result.image.pngData() ?? Data()
        avgColor = result.image.dominantColor ?? UIColor.white
    }

    /// `true` si el usuario ha elegido un pictograma distinto del icono por defecto y con datos válidos.
    private var hasSelectedPictogram: Bool {
        selectedImage != nil && selectedImage != Image(systemName: "figure.wave") && !selectedImageData.isEmpty
    }

    private var taskNameField: some View {
        VStack (spacing: 5) {
            TextField("", text: $taskName)
                .placeholder(when: taskName.isEmpty) {
                    Text("Nombre de la tarea".uppercased())
                }
                .keyboardType(.default)
                .submitLabel(.done)
                .onSubmit {
                    searchViewModel.searchText = taskName
                    searchViewModel.search()
                }
            Divider()
        }
        .foregroundColor(taskName.isEmpty ? .secondary : .primary)
    }

    private var pictogramField: some View {
        VStack (spacing: 5) {
            Button(action: {
                if !taskName.isEmpty {
                    searchViewModel.searchText = taskName
                    searchViewModel.search()
                }
                showingImageSearcher = true
                self.hideKeyboard()
            }) {
                HStack {
                    Text(hasSelectedPictogram ? "Pictograma".uppercased() : "Buscar Pictograma".uppercased())
                        .cornerRadius(10)
                        .padding(.bottom, -25)

                    Spacer()

                    if let image = selectedImage {
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 50, height: 50)
                            .cornerRadius(10)
                    }
                }
            }
            Divider()
        }
        .foregroundColor(hasSelectedPictogram ? .primary : .secondary)
    }

    private var startTimeField: some View {
        VStack (spacing: 5) {
            DatePicker("Hora de comienzo".uppercased(), selection: $startTime, displayedComponents: [.hourAndMinute])
            Divider()
        }
        .foregroundColor(startTime > zeroTime || endTime > startTime ? .primary : .secondary)
    }

    private var endTimeField: some View {
        VStack (spacing: 5) {
            DatePicker("Hora de fin".uppercased(), selection: $endTime, displayedComponents: [.hourAndMinute])
            Divider()
        }
        .foregroundColor(endTime > startTime ? .primary : .secondary)
    }

    private var saveButton: some View {
        Button(action: {
            performForm()
        }) {
            Text("Guardar".uppercased())
                .frame(maxWidth: .infinity)
                .padding()
                .font(.headline)
                .background(isFormValid ? Color.primary : Color.gray)
                .foregroundColor(
                    isFormValid ?
                        (colorScheme == .light ? .white : .black) :
                        (colorScheme == .light ? .black : .white)
                )
                .cornerRadius(5)
        }
        .disabled(!isFormValid)
        .alert(isPresented: $showAddErrorAlert) {
            Alert(title: Text(editingTask == nil ? "Error añadiendo tarea" : "Error editando tarea"),
                  message: Text(addErrorMessage),
                  dismissButton: .default(Text("OK"))
            )
        }
    }

    private func prefill(from task: PictoTask) {
        isStartTimeModified = true
        taskName = task.name
        startTime = todayTime(from: task.startDate)
        endTime = todayTime(from: task.endDate)
        selectedImage = Image(uiImage: task.uiImage)
        selectedImageData = Data(base64Encoded: task.imageData) ?? Data()
        avgColor = task.uiAvgColor
        validateForm()
    }

    private func todayTime(from date: Date) -> Date {
        let calendar = Calendar.current
        let time = calendar.dateComponents([.hour, .minute], from: date)
        var components = calendar.dateComponents([.year, .month, .day], from: .now)
        components.hour = time.hour
        components.minute = time.minute
        components.second = 0
        return calendar.date(from: components) ?? date
    }

    private func validateForm() {
        isFormValid = !taskName.isEmpty && hasSelectedPictogram && endTime > startTime
    }
    
    private func performForm() {
        let calendar = Calendar.current

        let startTimeWithHMS = startTime.timeOfDay(calendar: calendar)
        let endTimeWithHMS = endTime.timeOfDay(calendar: calendar)

        let result: TaskViewModel.AddTaskResult
        if let editing = editingTask {
            let edited = PictoTask(id: editing.id,
                                   imageData: selectedImageData,
                                   name: taskName,
                                   startDate: startTimeWithHMS,
                                   endDate: endTimeWithHMS,
                                   avgColorData: avgColor.encodeToData(),
                                   taskTodayDone: editing.taskTodayDone,
                                   stats: editing.stats)
            result = taskViewModel.updateTask(edited)
        } else {
            let task = PictoTask(imageData: selectedImageData,
                                 name: taskName,
                                 startDate: startTimeWithHMS,
                                 endDate: endTimeWithHMS,
                                 avgColorData: avgColor.encodeToData())
            result = taskViewModel.addTask(task)
        }

        switch result {
        case .overlaps(let overlapped):
            addErrorMessage = "La tarea que intentas añadir se superpone en el tiempo con \(overlapped), por favor, modifica el tiempo para que no se superpongan y vuelve a guardar"
            showAddErrorAlert = true
        case .invalidTimeRange:
            addErrorMessage = "La hora de fin debe ser posterior a la de inicio"
            showAddErrorAlert = true
        case .notFound:
            addErrorMessage = "La tarea ya no existe"
            showAddErrorAlert = true
        case .added:
            refreshHome.toggle()
            isPresentingAddView = false
        }
    }
}

struct ImageSearcherView: View {
    @Binding var selectedImage: Image?
    @ObservedObject var searchViewModel: SearchViewModel
    var onImageSelected: (PictogramResult) -> Void
    
    var body: some View {
        VStack {
            SearchView(viewModel: searchViewModel, onImageSelected: onImageSelected)
        }
        .padding()
    }
}

extension View {
    func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    
    func placeholder<Content: View>(
        when shouldShow: Bool,
        alignment: Alignment = .leading,
        @ViewBuilder placeholder: () -> Content) -> some View {
            
            ZStack(alignment: alignment) {
                placeholder().opacity(shouldShow ? 1 : 0)
                self
            }
        }
}

extension UIImage {
    var dominantColor: UIColor? {
        guard let cgImage = self.cgImage else {
                return nil
            }
            
            let width = cgImage.width
            let height = cgImage.height
            
            // Create a bitmap context
            let bytesPerPixel = 4 // RGBA
            let bytesPerRow = bytesPerPixel * width
            let bitsPerComponent = 8
            let bitmapInfo: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let bitmapContext = CGContext(data: nil,
                                                width: width,
                                                height: height,
                                                bitsPerComponent: bitsPerComponent,
                                                bytesPerRow: bytesPerRow,
                                                space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: bitmapInfo) else {
                return nil
            }
            
            // Draw the image in the bitmap context
            let imageRect = CGRect(x: 0, y: 0, width: width, height: height)
            bitmapContext.draw(cgImage, in: imageRect)
            
            // Get pixel data from the bitmap context
            guard let pixelData = bitmapContext.data else {
                return nil
            }
            
            let data = pixelData.bindMemory(to: UInt8.self, capacity: width * height * bytesPerPixel)
            
            var totalRed = 0
            var totalGreen = 0
            var totalBlue = 0
            var count = 0
            
            // Iterate through pixels and accumulate color components
            for pixel in 0..<(width * height) {
                let offset = pixel * bytesPerPixel
                let alpha = CGFloat(data[offset + 3]) / 255.0 // Alpha value
                
                // Skip transparent pixels
                if alpha > 0 {
                    totalRed += Int(data[offset])
                    totalGreen += Int(data[offset + 1])
                    totalBlue += Int(data[offset + 2])
                    count += 1
                }
            }
            
            // Imagen totalmente transparente: no hay color dominante (evita dividir entre 0 → NaN).
            guard count > 0 else {
                return nil
            }
            
            // Calculate average color components
            let averageRed = CGFloat(totalRed) / CGFloat(count)
            let averageGreen = CGFloat(totalGreen) / CGFloat(count)
            let averageBlue = CGFloat(totalBlue) / CGFloat(count)
            
            return UIColor(red: averageRed / 255.0, green: averageGreen / 255.0, blue: averageBlue / 255.0, alpha: 1.0)
        }
    
}
