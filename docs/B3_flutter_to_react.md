# B3 – Flutter to React Mapping

My project is developed using Flutter. If I implement the same application using React, I can use React components, hooks and state management to achieve similar functionality.

## 1. StatefulWidget → React Component

Flutter: `StatefulWidget`

React:  Component

In Flutter, StatefulWidget is used when the UI needs to change based on data.

In React, components are used to build the UI. Hooks manage changing data and component behaviour.

## 2. Provider / ChangeNotifier → React Context

Flutter: Provider and ChangeNotifier

React: Context API with useState

In Flutter, Provider shares application state and notifies the UI when data changes.

In React, Context API can share state between components without passing props through every level.

## 3. Stream Subscription → useEffect

Flutter: Stream subscription

React: useEffect

In Flutter, I listen to the DeviceSimulator reading stream and receive new sensor readings.

In React, I can use useEffect to subscribe to a data stream and return a cleanup function to cancel the subscription when the component is removed.

## 4. Selector → Selective Component Updates

Flutter: Provider Selector

React: useContext with selector-based state management

In Flutter, Selector rebuilds a widget only when the selected data changes.

In React, selector-based state management helps components subscribe only to the state they need.

## 5. CustomPainter → Canvas / SVG

Flutter: CustomPainter

React: HTML Canvas API or SVG

In Flutter, CustomPainter draws the sensor line chart and displays gaps between missing sequence numbers.

In React, I can use Canvas or SVG to draw the sensor graph and show gaps between readings.

## Conclusion

The main business logic of my application can remain similar when moving from Flutter to React. I would replace Flutter widgets and Provider with React components, hooks and suitable state management tools.  